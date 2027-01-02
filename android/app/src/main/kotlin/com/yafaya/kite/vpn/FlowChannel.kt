package com.yafaya.kite.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.EventChannel
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Libbox

/** 单独订阅可拿到打开页面时的活跃连接，后台的流量统计无需保留域名。 */
internal class FlowChannel : EventChannel.StreamHandler, VpnListener {
    private var session: FlowSession? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        session = FlowSession(events).also { it.start() }
        VpnState.addListener(this)
    }

    override fun onCancel(arguments: Any?) {
        VpnState.removeListener(this)
        session?.close()
        session = null
    }

    // 只复用亮屏采样的时机，流量去向仍独立统计直连和代理连接。
    override fun onTraffic(sample: TrafficSample) {
        session?.publishLater()
    }
}

private class FlowSession(private val sink: EventChannel.EventSink) : CommandEvents.Listener {
    private val callbacks = CommandEvents(this)
    private val client = Libbox.newCommandClient(callbacks, CommandClientOptions().apply {
        addCommand(Libbox.CommandConnections)
    })
    private val main = Handler(Looper.getMainLooper())
    private val batch = FlowBatch()
    private val publishTask = Runnable(::publish)
    @Volatile private var closed = false

    fun start() = kernelThread.execute {
        if (closed) return@execute
        try {
            client.connect()
        } catch (e: Exception) {
            callbacks.detach()
            Log.w("Kite", "订阅流量去向失败", e)
            main.post { if (!closed) sink.endOfStream() }
        }
    }

    fun close() {
        closed = true
        callbacks.detach()
        kernelThread.execute { client.disconnect() }
    }

    fun publishLater() {
        // 静置无增量时直接在主线程短路，省去每秒跨线程投递空任务的开销。
        if (!closed && batch.hasChanges) kernelThread.execute(publishTask)
    }

    private fun publish() {
        if (closed || !batch.hasChanges) return
        val changes = batch.drain()
        if (changes.isNotEmpty()) {
            main.post { if (!closed) sink.success(changes) }
        }
    }

    override fun writeConnectionEvents(events: ConnectionEvents) = kernelThread.execute {
        if (closed) return@execute
        val iterator = events.iterator()
        while (iterator.hasNext()) {
            val event = iterator.next()
            when (event.type.toLong()) {
                Libbox.ConnectionEventNew -> {
                    val item = event.connection ?: continue
                    // 首批还含打开页面前已关闭的历史连接。只从当前活跃的 TUN 连接开始。
                    if (item.closedAt != 0L || item.inbound != "tun-in") continue
                    batch.open(
                        event.getID(), item.displayDestination(), item.outbound, item.rule,
                        item.uplinkTotal + item.downlinkTotal,
                    )
                }
                Libbox.ConnectionEventUpdate -> {
                    val delta = event.uplinkDelta + event.downlinkDelta
                    if (delta != 0L && batch.hasActive) batch.update(event.getID(), delta)
                }
                Libbox.ConnectionEventClosed -> {
                    if (batch.hasActive) {
                        batch.close(
                            event.getID(), event.connection?.let { it.uplinkTotal + it.downlinkTotal },
                        )
                    }
                }
            }
        }
        // 打开页面时的快照立即可见。熄屏期间只合并后续增量，亮屏首帧再送出。
        if (events.reset) publish()
    }
}
