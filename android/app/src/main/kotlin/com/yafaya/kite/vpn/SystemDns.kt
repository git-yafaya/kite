// 内核里 type 为 local 的 DNS 服务器: 交给系统在当前网络上解析, 和不开 VPN 时走同一条路.
package com.yafaya.kite.vpn

import android.net.DnsResolver
import android.net.Network
import android.os.CancellationSignal
import io.nekohasekai.libbox.ExchangeContext
import io.nekohasekai.libbox.LocalDNSTransport
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/** 阶梯式对冲重发间隔 (毫秒): 首包丢失 200ms 即快速对冲, 总等待上限 3 秒防止底层无回调卡死内核线程. */
internal val HEDGED_WAIT_MILLIS = longArrayOf(200L, 400L, 800L, 1_600L)

/** 先断后连 (break-before-make) 切网期间最多给一次短暂恢复窗口; 仍断网则快速失败. */
internal const val HANDOVER_GRACE_MILLIS = 200L

/** DNS 的 SERVFAIL. 用 errnoCode 报错的话内核不会回应, 应用要一直等到超时. */
internal const val SERVER_FAILURE = 2

internal interface DnsExchange {
    fun onCancel(action: () -> Unit)
    fun rawSuccess(answer: ByteArray)
    fun errorCode(code: Int)
}

internal interface DnsQueryCallback {
    fun onAnswer(answer: ByteArray, rcode: Int)
    fun onError()
}

class SystemDns(networkMonitor: DefaultNetworkMonitor) : LocalDNSTransport {
    private val resolver = HedgedDns<Network>(
        currentNetwork = networkMonitor::network,
        sendQuery = { network, message, bypassCache, callback ->
            val signal = CancellationSignal()
            val flags = if (bypassCache) DnsResolver.FLAG_NO_CACHE_LOOKUP else DnsResolver.FLAG_EMPTY
            DnsResolver.getInstance().rawQuery(
                network,
                message,
                flags,
                Runnable::run,
                signal,
                object : DnsResolver.Callback<ByteArray> {
                    override fun onAnswer(answer: ByteArray, rcode: Int) = callback.onAnswer(answer, rcode)
                    override fun onError(error: DnsResolver.DnsException) = callback.onError()
                },
            )
            signal::cancel
        },
    )

    // 传递完整的 DNS 报文, 内核因此只会调用 exchange.
    override fun raw() = true

    override fun lookup(ctx: ExchangeContext, network: String, domain: String): Unit =
        throw UnsupportedOperationException("lookup")

    /** 内核在单独的线程里调用, 要等到有结果才能返回. */
    override fun exchange(ctx: ExchangeContext, message: ByteArray) {
        resolver.exchange(
            object : DnsExchange {
                override fun onCancel(action: () -> Unit) = ctx.onCancel { action() }
                override fun rawSuccess(answer: ByteArray) = ctx.rawSuccess(answer)
                override fun errorCode(code: Int) = ctx.errorCode(code)
            },
            message,
        )
    }
}

internal class HedgedDns<N : Any>(
    private val currentNetwork: () -> N?,
    private val sendQuery: (network: N, message: ByteArray, bypassCache: Boolean, callback: DnsQueryCallback) -> (() -> Unit),
    private val waitMillis: LongArray = HEDGED_WAIT_MILLIS,
    private val handoverGraceMillis: Long = HANDOVER_GRACE_MILLIS,
    private val totalBudgetMillis: Long = waitMillis.sum(),
) {
    private class NetworkRound<N : Any>(
        val network: N,
        val inFlight: AtomicInteger = AtomicInteger(),
    )

    fun exchange(ctx: DnsExchange, message: ByteArray) {
        var initialNetwork = currentNetwork()
        if (initialNetwork == null) {
            ctx.errorCode(SERVER_FAILURE)
            return
        }
        val deadlineNanos = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(totalBudgetMillis)
        fun remainingMillis(): Long {
            val remainingNanos = deadlineNanos - System.nanoTime()
            return if (remainingNanos <= 0L) 0L else (remainingNanos + 999_999L) / 1_000_000L
        }

        val done = CountDownLatch(1)
        val answered = AtomicBoolean()
        val currentStepWake = AtomicReference<CountDownLatch?>()
        fun wakeCurrentStep() {
            currentStepWake.get()?.countDown()
        }
        // 只认最先到的结果: 返回之后内核就会读 ctx, 不能再写.
        fun finish(write: () -> Unit) {
            if (!answered.compareAndSet(false, true)) return
            write()
            done.countDown()
            wakeCurrentStep()
        }
        ctx.onCancel { finish {} }

        val cancels = CopyOnWriteArrayList<() -> Unit>()
        fun cancelPending() {
            val snapshot = cancels.toList()
            cancels.clear()
            snapshot.forEach { it() }
        }

        try {
            val activeRound = AtomicReference<NetworkRound<N>?>()
            val graceUsed = AtomicBoolean(false)
            val queriedNetworks = HashSet<N>()
            var networkAttempt = 0
            var switchedNetwork = false

            // 系统要等 5 秒才重发丢掉的包, 内核又会让同一域名的重试一起等, 所以这里按阶梯提前对冲重发并动态跟随最新网络.
            while (!answered.get()) {
                var network = if (activeRound.get() == null && initialNetwork != null) {
                    initialNetwork.also { initialNetwork = null }
                } else {
                    currentNetwork()
                }
                if (network == null) {
                    activeRound.set(null)
                    cancelPending()
                    val budgetMs = remainingMillis()
                    if (handoverGraceMillis > 0L && budgetMs > 0L && graceUsed.compareAndSet(false, true)) {
                        if (done.await(minOf(handoverGraceMillis, budgetMs), TimeUnit.MILLISECONDS)) break
                        network = currentNetwork()
                    }
                    if (network == null) break
                }

                val previousRound = activeRound.get()
                val sameNetwork = previousRound?.network == network
                val round: NetworkRound<N>
                if (sameNetwork) {
                    if (networkAttempt >= waitMillis.size) {
                        // 末轮等待结束瞬间若恰好切到新网络且仍在总预算内, 下一轮立即向新网络发包.
                        val latest = currentNetwork()
                        if (latest != null && latest != network && latest !in queriedNetworks && remainingMillis() > 0L) {
                            continue
                        }
                        break
                    }
                    if (switchedNetwork && remainingMillis() <= 0L) break
                    round = previousRound
                } else {
                    if (queriedNetworks.isNotEmpty()) {
                        if (network in queriedNetworks || remainingMillis() <= 0L) break
                        switchedNetwork = true
                        activeRound.set(null)
                        cancelPending()
                    }
                    networkAttempt = 0
                    round = NetworkRound(network)
                    activeRound.set(round)
                    queriedNetworks.add(network)
                }

                val stepWake = CountDownLatch(1)
                currentStepWake.set(stepWake)
                if (answered.get()) break

                val attemptIndex = networkAttempt
                networkAttempt++
                round.inFlight.incrementAndGet()
                // 同一网络重发时跳过系统缓存, 否则系统会让它等前一次的结果; 切到新网络首次查询可命中新网络缓存.
                val cancel = sendQuery(
                    network,
                    message,
                    sameNetwork,
                    object : DnsQueryCallback {
                        override fun onAnswer(answer: ByteArray, rcode: Int) {
                            finish { if (rcode == 0) ctx.rawSuccess(answer) else ctx.errorCode(rcode) }
                        }

                        override fun onError() {
                            if (activeRound.get() !== round) return
                            val remaining = round.inFlight.decrementAndGet()
                            val latest = currentNetwork()
                            if (activeRound.get() !== round) return
                            when {
                                // 底层已切到尚未查询的新网络且仍在总时间预算内: 立即唤醒当前等待轮次向新网络发包.
                                latest != null && latest != round.network && latest !in queriedNetworks && remainingMillis() > 0L ->
                                    wakeCurrentStep()
                                // 刚断网且仍有宽限预算: 唤醒主循环进入一次切网宽限窗口, 若恢复蜂窝则继续, 否则快速失败.
                                latest == null && !graceUsed.get() && handoverGraceMillis > 0L && remainingMillis() > 0L ->
                                    wakeCurrentStep()
                                // 同一网络仍有其他对冲请求在途时等其结果; 全部失败且未切向新网络则立即返回 SERVFAIL.
                                remaining <= 0 -> {
                                    val recheck = currentNetwork()
                                    val hasNewNetwork = recheck != null && recheck != round.network && recheck !in queriedNetworks
                                    val canUseGrace = recheck == null && !graceUsed.get() && handoverGraceMillis > 0L
                                    if ((hasNewNetwork || canUseGrace) && remainingMillis() > 0L) {
                                        wakeCurrentStep()
                                    } else {
                                        finish { ctx.errorCode(SERVER_FAILURE) }
                                    }
                                }
                            }
                        }
                    },
                )
                cancels.add(cancel)
                if (answered.get()) break

                val plannedWaitMs = waitMillis[attemptIndex]
                val waitMs = if (switchedNetwork) {
                    val budgetMs = remainingMillis()
                    if (budgetMs <= 0L) break
                    minOf(plannedWaitMs, budgetMs)
                } else {
                    plannedWaitMs
                }
                stepWake.await(waitMs, TimeUnit.MILLISECONDS)
            }
            finish { ctx.errorCode(SERVER_FAILURE) }
        } finally {
            cancelPending()
        }
    }
}
