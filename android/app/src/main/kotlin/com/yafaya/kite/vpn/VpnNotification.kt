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

private val SPEED_UNITS = arrayOf("KB", "MB")

/** 对通知实际展示的 `(title, text)` 去重；断开 `reset()` 时清空缓存，消除亮屏静置每秒跨进程 `notify()` 开销。 */
internal class NotificationDeduper {
    private var displayedTitle: String? = null
    private var displayedText: String? = null
    private var displayedSpeed: Bytes? = null

    @Synchronized
    fun onShow(title: String, text: String) {
        displayedTitle = title
        displayedText = text
        displayedSpeed = null
    }

    /** 内容变化时返回格式化后的速率文本；完全相同时返回 null 以跳过 `NotificationManager.notify`。 */
    @Synchronized
    fun nextTextIfChanged(title: String, speed: Bytes): String? {
        if (title == displayedTitle && speed == displayedSpeed) return null
        val text = formatSpeedLine(speed)
        displayedSpeed = speed
        if (title == displayedTitle && text == displayedText) return null
        displayedTitle = title
        displayedText = text
        return text
    }

    @Synchronized
    fun reset() {
        displayedTitle = null
        displayedText = null
        displayedSpeed = null
    }
}

internal fun formatSpeedLine(speed: Bytes): String =
    "↑ ${formatSpeed(speed.up)}   ↓ ${formatSpeed(speed.down)}"

internal class VpnNotification(private val service: Service, private val stopIntent: Intent) {
    private companion object {
        const val CHANNEL = "vpn"
        const val ID = 1
    }

    private val manager = service.getSystemService(NotificationManager::class.java)
    private val deduper = NotificationDeduper()
    private var channelCreated = false

    private val openIntent by lazy {
        PendingIntent.getActivity(service, 0, MainActivity.launchIntent(service), PendingIntent.FLAG_IMMUTABLE)
    }
    private val stopAction by lazy {
        val stop = PendingIntent.getService(service, 0, stopIntent, PendingIntent.FLAG_IMMUTABLE)
        Notification.Action.Builder(null as Icon?, "断开", stop).build()
    }

    fun show() {
        if (!channelCreated) {
            manager.createNotificationChannel(NotificationChannel(CHANNEL, "VPN", NotificationManager.IMPORTANCE_LOW))
            channelCreated = true
        }
        deduper.onShow("正在连接", "")
        service.startForeground(ID, build("正在连接", ""))
    }

    fun render(title: String, speed: Bytes) {
        val text = deduper.nextTextIfChanged(title, speed) ?: return
        manager.notify(ID, build(title, text))
    }

    fun close() {
        deduper.reset()
        service.stopForeground(Service.STOP_FOREGROUND_REMOVE)
    }

    private fun build(title: String, text: String): Notification =
        Notification.Builder(service, CHANNEL)
            .setSmallIcon(R.drawable.ic_tile)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(openIntent)
            .addAction(stopAction)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setShowWhen(false)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
}

/** 写法与 lib/ui/labels.dart 的 formatSpeed 一致. */
internal fun formatSpeed(bytes: Long): String {
    if (bytes < 1024L) return "$bytes B/s"
    var value = bytes / 1024.0
    for (unit in SPEED_UNITS) {
        if (value < 1024.0) return String.format(Locale.US, "%.1f %s/s", value, unit)
        value /= 1024.0
    }
    return String.format(Locale.US, "%.1f GB/s", value)
}
