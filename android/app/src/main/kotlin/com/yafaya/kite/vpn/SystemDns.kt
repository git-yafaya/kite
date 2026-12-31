// 内核里 type 为 local 的 DNS 服务器: 交给系统在当前网络上解析, 和不开 VPN 时走同一条路.
package com.yafaya.kite.vpn

import android.net.DnsResolver
import android.os.CancellationSignal
import android.system.ErrnoException
import android.system.OsConstants
import io.nekohasekai.libbox.ExchangeContext
import io.nekohasekai.libbox.LocalDNSTransport
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

private const val MAX_QUERIES = 4
private const val RETRY_MILLIS = 500L

class SystemDns(private val networkMonitor: DefaultNetworkMonitor) : LocalDNSTransport {
    // 传递完整的 DNS 报文, 内核因此只会调用 exchange.
    override fun raw() = true

    override fun lookup(ctx: ExchangeContext, network: String, domain: String): Unit =
        throw UnsupportedOperationException("lookup")

    /** 内核在单独的线程里调用, 要等到有结果才能返回. */
    override fun exchange(ctx: ExchangeContext, message: ByteArray) {
        val network = networkMonitor.network
        if (network == null) {
            ctx.errnoCode(OsConstants.ENETUNREACH)
            return
        }
        val done = CountDownLatch(1)
        val answered = AtomicBoolean()
        // 只认最先到的结果: 返回之后内核就会读 ctx, 不能再写.
        fun finish(write: () -> Unit) {
            if (!answered.compareAndSet(false, true)) return
            write()
            done.countDown()
        }
        ctx.onCancel { finish {} }

        val callback = object : DnsResolver.Callback<ByteArray> {
            override fun onAnswer(answer: ByteArray, rcode: Int) =
                finish { if (rcode == 0) ctx.rawSuccess(answer) else ctx.errorCode(rcode) }

            override fun onError(error: DnsResolver.DnsException) =
                finish { ctx.errnoCode((error.cause as? ErrnoException)?.errno ?: OsConstants.EIO) }
        }
        val signals = mutableListOf<CancellationSignal>()
        // 系统要等 5 秒才重发丢掉的包, 内核又会让同一域名的重试一起等, 所以这里自己提前重发.
        do {
            // 重发时跳过系统缓存, 否则系统会让它等前一次的结果.
            val flags = if (signals.isEmpty()) DnsResolver.FLAG_EMPTY else DnsResolver.FLAG_NO_CACHE_LOOKUP
            val signal = CancellationSignal().also(signals::add)
            DnsResolver.getInstance().rawQuery(network, message, flags, Runnable::run, signal, callback)
        } while (!done.await(RETRY_MILLIS, TimeUnit.MILLISECONDS) && signals.size < MAX_QUERIES)
        done.await()
        signals.forEach(CancellationSignal::cancel)
    }
}
