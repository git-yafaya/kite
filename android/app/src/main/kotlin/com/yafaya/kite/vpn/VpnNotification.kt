// 前台通知只负责展示。节点和代理流量来自当前 VPN 服务的同一份采样。
package com.yafaya.kite.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.graphics.drawable.Icon
import com.yafaya.kite.MainActivity
import com.yafaya.kite.R
import java.util.Locale

internal class VpnNotification(private val service: Service, private val stopIntent: Intent) {
    private companion object {
        const val CHANNEL = "vpn"
        const val ID = 1
    }

    private val manager = service.getSystemService(NotificationManager::class.java)
    private var displayed: Pair<String, String>? = null

    fun show() {
        manager.createNotificationChannel(NotificationChannel(CHANNEL, "VPN", NotificationManager.IMPORTANCE_LOW))
        displayed = null
        service.startForeground(ID, build("正在连接", ""))
    }

    fun render(title: String, speed: Bytes) {
        val text = "↑ ${formatSpeed(speed.up)}   ↓ ${formatSpeed(speed.down)}"
        val next = title to text
        if (next == displayed) return
        displayed = next
        manager.notify(ID, build(title, text))
    }

    fun close() = service.stopForeground(Service.STOP_FOREGROUND_REMOVE)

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
