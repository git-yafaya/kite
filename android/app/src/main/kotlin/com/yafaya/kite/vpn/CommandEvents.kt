package com.yafaya.kite.vpn

import io.nekohasekai.libbox.CommandClientHandler
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.LogIterator
import io.nekohasekai.libbox.OutboundGroupItemIterator
import io.nekohasekai.libbox.OutboundGroupIterator
import io.nekohasekai.libbox.StatusMessage
import io.nekohasekai.libbox.StringIterator

/** Go 端持有回调，监听者又持有客户端。断开时显式释放监听者，避免跨运行时循环引用。 */
internal class CommandEvents(@Volatile private var listener: Listener?) : CommandClientHandler {
    interface Listener {
        fun writeConnectionEvents(events: ConnectionEvents)
        fun writeGroups(message: OutboundGroupIterator) {}
        fun updateClashMode(newMode: String) {}
    }

    fun detach() {
        listener = null
    }

    override fun writeConnectionEvents(events: ConnectionEvents) { listener?.writeConnectionEvents(events) }
    override fun writeGroups(message: OutboundGroupIterator) { listener?.writeGroups(message) }
    override fun initializeClashMode(modeList: StringIterator, currentMode: String) = updateClashMode(currentMode)
    override fun updateClashMode(newMode: String) { listener?.updateClashMode(newMode) }

    override fun connected() {}
    override fun disconnected(message: String) {}
    override fun setDefaultLogLevel(level: Int) {}
    override fun clearLogs() {}
    override fun writeLogs(messageList: LogIterator) {}
    override fun writeOutbounds(message: OutboundGroupItemIterator) {}
    override fun writeStatus(message: StatusMessage) {}
}
