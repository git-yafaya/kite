// VPN 的前台通知: 显示当前节点和上下行网速, 可在通知里断开. 节点名同时给控制中心的开关用.
package com.yafaya.kite.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.drawable.Icon
import android.os.PowerManager
import com.yafaya.kite.MainActivity
import com.yafaya.kite.R
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator
import java.util.Locale

/** [watch] 和 [close] 只在 [kernelThread] 里调用. */
class VpnNotification(private val service: Service, private val stopIntent: Intent) {
    private companion object {
        const val CHANNEL = "vpn"
        const val ID = 1

        // 与 lib/config/singbox_config.dart 里的 tag 一致
        const val PROXY_TAG = "proxy"
        const val AUTO_TAG = "auto"
    }

    private val manager = service.getSystemService(NotificationManager::class.java)
    private var client: CommandClient? = null
    private var watching = false

    // 以下三项由内核的线程更新
    private var nodeNames = emptyMap<String, String>()
    private var title = ""
    private var text = ""

    private val screenReceiver = object : BroadcastReceiver() {
        // 熄屏时没人看, 停掉每秒一次的推送省电
        override fun onReceive(context: Context, intent: Intent) = kernelThread.execute {
            if (watching) if (intent.action == Intent.ACTION_SCREEN_ON) subscribe() else unsubscribe()
        }
    }

    fun show() {
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "VPN", NotificationManager.IMPORTANCE_LOW))
        service.startForeground(ID, build("正在连接", ""))
    }

    /** 内核启动或重载后调用, 开始跟随节点和网速. [names] 是节点 id 到名称. */
    fun watch(names: Map<String, String>) {
        synchronized(this) {
            nodeNames = names
            title = "已连接"
            text = ""
        }
        if (!watching) {
            watching = true
            service.registerReceiver(screenReceiver, IntentFilter(Intent.ACTION_SCREEN_ON).apply { addAction(Intent.ACTION_SCREEN_OFF) })
        }
        // 重新订阅会马上收到一次当前节点
        unsubscribe()
        update {}
        if (service.getSystemService(PowerManager::class.java).isInteractive) subscribe()
    }

    fun close() {
        if (watching) {
            service.unregisterReceiver(screenReceiver)
            synchronized(this) { watching = false }
            unsubscribe()
            VpnState.postNode(null)
        }
        service.stopForeground(Service.STOP_FOREGROUND_REMOVE)
    }

    private fun subscribe() {
        if (client != null) return
        val options = CommandClientOptions().apply {
            addCommand(Libbox.CommandStatus)
            addCommand(Libbox.CommandGroup)
        }
        client = Libbox.newCommandClient(KernelEvents(), options).also { it.connect() }
    }

    private fun unsubscribe() {
        client?.disconnect()
        client = null
    }

    /** 关闭后迟到的推送不能再发通知, 否则会留下一条关不掉的. */
    @Synchronized
    private fun update(change: () -> Unit) {
        if (!watching) return
        change()
        manager.notify(ID, build(title, text))
    }

    private fun build(title: String, text: String): Notification {
        val open = PendingIntent.getActivity(service, 0, Intent(service, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val stop = PendingIntent.getService(service, 0, stopIntent, PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(service, CHANNEL)
            .setSmallIcon(R.drawable.ic_tile)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(open)
            .addAction(Notification.Action.Builder(null as Icon?, "断开", stop).build())
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    private inner class KernelEvents : CommandClientHandler {
        override fun writeStatus(message: StatusMessage) {
            // 重载后总流量从零算起, 差值会短暂为负
            val speed = "↑ ${formatSpeed(maxOf(0, message.uplink))}   ↓ ${formatSpeed(maxOf(0, message.downlink))}"
            if (speed != text) update { text = speed }
        }

        override fun writeGroups(message: OutboundGroupIterator) {
            val selected = buildMap {
                while (message.hasNext()) message.next().let { put(it.tag, it.selected) }
            }
            // 重载途中内核会推一次空列表
            val tag = selected[PROXY_TAG] ?: return
            val name = if (tag == AUTO_TAG) {
                listOfNotNull("自动", nodeNames[selected[AUTO_TAG]]).joinToString(" · ")
            } else {
                nodeNames[tag] ?: return
            }
            if (name == title) return
            update {
                title = name
                VpnState.postNode(name)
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

        override fun writeConnectionEvents(events: ConnectionEvents) {}
    }
}

/** 写法与 lib/ui/labels.dart 的 formatSpeed 一致. */
private fun formatSpeed(bytes: Long): String {
    var value = bytes.toDouble()
    for (unit in listOf("B", "KB", "MB")) {
        if (value < 1024) return if (unit == "B") "$bytes B/s" else String.format(Locale.US, "%.1f %s/s", value, unit)
        value /= 1024
    }
    return String.format(Locale.US, "%.1f GB/s", value)
}
