package com.yafaya.kite.vpn

import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.plugin.common.EventChannel
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Libbox
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

/** 单独订阅可拿到打开页面时的活跃连接，后台的流量统计无需保留域名。 */
internal class FlowChannel : EventChannel.StreamHandler {
    private var session: FlowSession? = null

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        session = FlowSession(events).also { it.start() }
    }

    override fun onCancel(arguments: Any?) {
        session?.close()
        session = null
    }
}

private class FlowSession(private val sink: EventChannel.EventSink) : CommandEvents.Listener {
    private val callbacks = CommandEvents(this)
    private val client = Libbox.newCommandClient(callbacks, CommandClientOptions().apply {
        addCommand(Libbox.CommandConnections)
    })
    private val main = Handler(Looper.getMainLooper())
    private val batch = FlowBatch()
    private var flush: ScheduledFuture<*>? = null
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
        kernelThread.execute {
            flush?.cancel(false)
            client.disconnect()
        }
    }

    override fun writeConnectionEvents(events: ConnectionEvents) = kernelThread.execute {
        if (closed) return@execute
        val iterator = events.iterator()
        while (iterator.hasNext()) {
            val event = iterator.next()
            when (event.type.toLong()) {
                Libbox.ConnectionEventNew -> {
                    val item = event.connection
                    // 首批还含打开页面前已关闭的历史连接。只从当前活跃的 TUN 连接开始。
                    if (item.closedAt != 0L || item.inbound != "tun-in") continue
                    batch.open(
                        event.getID(), item.displayDestination(), item.outbound, item.rule,
                        item.uplinkTotal + item.downlinkTotal,
                    )
                }
                Libbox.ConnectionEventUpdate -> batch.update(event.getID(), event.uplinkDelta + event.downlinkDelta)
                Libbox.ConnectionEventClosed -> batch.close(
                    event.getID(), event.connection?.let { it.uplinkTotal + it.downlinkTotal },
                )
            }
        }
        if (batch.hasChanges && flush == null) {
            // 第一批立即显示，之后每秒最多交付一次，没有变化时不唤醒。
            flush = kernelThread.schedule({
                flush = null
                val changes = batch.drain()
                main.post { if (!closed) sink.success(changes) }
            }, if (events.reset) 0L else 1L, TimeUnit.SECONDS)
        }
    }
}
