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
) {
    fun exchange(ctx: DnsExchange, message: ByteArray) {
        var initialNetwork = currentNetwork()
        if (initialNetwork == null) {
            ctx.errorCode(SERVER_FAILURE)
            return
        }
        val done = CountDownLatch(1)
        val answered = AtomicBoolean()
        val currentStepWake = AtomicReference<CountDownLatch?>()
        // 只认最先到的结果: 返回之后内核就会读 ctx, 不能再写.
        fun finish(write: () -> Unit) {
            if (!answered.compareAndSet(false, true)) return
            write()
            done.countDown()
            currentStepWake.get()?.countDown()
        }
        ctx.onCancel { finish {} }

        val cancels = CopyOnWriteArrayList<() -> Unit>()
        fun cancelPending() {
            val snapshot = cancels.toList()
            cancels.clear()
            snapshot.forEach { it() }
        }

        try {
            val activeQueriedNetwork = AtomicReference<N?>()
            val inFlight = AtomicInteger()
            var graceUsed = false
            // 系统要等 5 秒才重发丢掉的包, 内核又会让同一域名的重试一起等, 所以这里按阶梯提前对冲重发并动态跟随最新网络.
            for (attempt in waitMillis.indices) {
                if (answered.get()) break
                var network = if (attempt == 0) initialNetwork else currentNetwork()
                initialNetwork = null
                if (network == null) {
                    if (!graceUsed && handoverGraceMillis > 0L) {
                        graceUsed = true
                        if (done.await(handoverGraceMillis, TimeUnit.MILLISECONDS)) break
                        network = currentNetwork()
                    }
                    if (network == null) break
                }
                val previousNetwork = activeQueriedNetwork.getAndSet(network)
                val sameNetwork = network == previousNetwork
                if (!sameNetwork && previousNetwork != null) {
                    inFlight.set(0)
                    cancelPending()
                }

                val stepWake = CountDownLatch(1)
                currentStepWake.set(stepWake)
                if (answered.get()) break

                val queryNetwork = network
                inFlight.incrementAndGet()
                // 同一网络重发时跳过系统缓存, 否则系统会让它等前一次的结果; 切到新网络首次查询可命中新网络缓存.
                val cancel = sendQuery(
                    queryNetwork,
                    message,
                    sameNetwork,
                    object : DnsQueryCallback {
                        override fun onAnswer(answer: ByteArray, rcode: Int) {
                            finish { if (rcode == 0) ctx.rawSuccess(answer) else ctx.errorCode(rcode) }
                            stepWake.countDown()
                        }

                        override fun onError() {
                            val latest = currentNetwork()
                            if (activeQueriedNetwork.get() != queryNetwork) return
                            val remaining = inFlight.decrementAndGet()
                            when {
                                // 底层已切到新网络: 立即唤醒循环向新网络发包, 不让失效旧网络的报错误杀解析.
                                latest != null && latest != queryNetwork -> stepWake.countDown()
                                // 刚断网且还有重试机会: 进入一次切网宽限窗口, 若恢复蜂窝则继续, 否则快速失败.
                                latest == null && !graceUsed && attempt + 1 < waitMillis.size -> stepWake.countDown()
                                // 同一网络仍有其他对冲请求在途时等其结果; 全部失败则立即返回 SERVFAIL.
                                remaining <= 0 -> {
                                    finish { ctx.errorCode(SERVER_FAILURE) }
                                    stepWake.countDown()
                                }
                            }
                        }
                    },
                )
                cancels.add(cancel)
                if (answered.get()) break
                stepWake.await(waitMillis[attempt], TimeUnit.MILLISECONDS)
            }
            finish { ctx.errorCode(SERVER_FAILURE) }
        } finally {
            cancelPending()
        }
    }
}
