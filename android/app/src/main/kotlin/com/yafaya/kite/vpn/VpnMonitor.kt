// 每次内核启动只订阅一次。熄屏暂停界面采样，连接事件继续结算，避免丢失短连接。
package com.yafaya.kite.vpn

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator
import org.json.JSONObject
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

internal class VpnMonitor(
    private val service: Service,
    private val notification: VpnNotification,
    private val names: Map<String, String>,
    previous: Bytes,
) : CommandClientHandler {
    private val traffic = ProxyTraffic(previous)
    private val client = Libbox.newCommandClient(this, CommandClientOptions().apply {
        addCommand(Libbox.CommandConnections)
        addCommand(Libbox.CommandGroup)
    })
    private var ticker: ScheduledFuture<*>? = null
    private var closed = false
    private var title = "已连接"
    private var speed = Bytes()

    private val screen = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = kernelThread.execute {
            if (closed) return@execute
            if (intent.action == Intent.ACTION_SCREEN_ON) resume() else pause()
        }
    }

    fun start() {
        client.connect()
        service.registerReceiver(screen, IntentFilter(Intent.ACTION_SCREEN_ON).apply {
            addAction(Intent.ACTION_SCREEN_OFF)
        })
        // 等服务发出 started 再推首帧，避免界面在 starting 期间丢掉重载前的累计值。
        kernelThread.execute {
            if (!closed && service.getSystemService(PowerManager::class.java).isInteractive) resume()
        }
    }

    private fun resume() {
        if (ticker != null) return
        // 熄屏期间的字节属于总量，不应全部画成亮屏后第一秒的速度。
        publish(TrafficSample(Bytes(), traffic.sample().total))
        ticker = kernelThread.scheduleAtFixedRate({
            publish(traffic.sample())
        }, 1, 1, TimeUnit.SECONDS)
    }

    private fun pause() {
        ticker?.cancel(false)
        ticker = null
    }

    private fun publish(sample: TrafficSample) {
        speed = sample.speed
        VpnState.postTraffic(sample)
        notification.render(title, speed)
    }

    /** 重载前获取未满一秒的活跃连接尾量。两次配置沿用同一个本机控制器地址和密钥。 */
    fun finish(clash: JSONObject): Bytes {
        val http = Libbox.newHTTPClient()
        try {
            val request = http.newRequest()
            request.setURL("http://${clash.getString("external_controller")}/connections")
            request.setHeader("Authorization", "Bearer ${clash.getString("secret")}")
            val list = JSONObject(request.execute().getContent().value).getJSONArray("connections")
            return traffic.finish(buildMap {
                for (i in 0 until list.length()) {
                    val item = list.getJSONObject(i)
                    put(item.getString("id"), Bytes(item.getLong("upload"), item.getLong("download")))
                }
            })
        } finally {
            http.close()
        }
    }

    fun close() {
        closed = true
        pause()
        service.unregisterReceiver(screen)
        client.disconnect()
    }

    override fun writeConnectionEvents(events: ConnectionEvents) {
        val iterator = events.iterator()
        while (iterator.hasNext()) {
            val event = iterator.next()
            val id = event.getID()
            when (event.type.toLong()) {
                Libbox.ConnectionEventUpdate -> traffic.update(id, Bytes(event.uplinkDelta, event.downlinkDelta))
                Libbox.ConnectionEventNew, Libbox.ConnectionEventClosed -> {
                    val item = event.connection
                    if (item == null) {
                        traffic.forget(id)
                        continue
                    }
                    traffic.record(
                        id, item.inbound, item.outboundType, Bytes(item.uplinkTotal, item.downlinkTotal),
                        event.type.toLong() == Libbox.ConnectionEventClosed || item.closedAt != 0L,
                    )
                }
            }
        }
    }

    override fun writeGroups(message: OutboundGroupIterator) {
        val selected = buildMap {
            while (message.hasNext()) message.next().let { put(it.tag, it.selected) }
        }
        val tag = selected["proxy"] ?: return
        val autoId = selected["auto"]?.ifEmpty { null }
        val name = if (tag == "auto") {
            listOfNotNull("自动", names[autoId]).joinToString(" · ")
        } else {
            names[tag] ?: return
        }
        kernelThread.execute {
            if (closed) return@execute
            VpnState.postGroup(name, autoId)
            title = name
            if (ticker != null) notification.render(title, speed)
        }
    }

    override fun connected() {}
    override fun disconnected(message: String) {}
    override fun setDefaultLogLevel(level: Int) {}
    override fun clearLogs() {}
    override fun writeLogs(messageList: LogIterator) {}
    override fun writeOutbounds(message: OutboundGroupItemIterator) {}
    override fun initializeClashMode(modeList: StringIterator, currentMode: String) {}
    override fun updateClashMode(newMode: String) {}
    override fun writeStatus(message: StatusMessage) {}
}
