package com.yafaya.kite.vpn

/** 新请求长时间收不到响应时触发组测速，节点是否可用仍由 sing-box 判断。时间单位为毫秒。 */
internal class AutoRecovery {
    private companion object {
        const val STALL_MS = 3_000L
        // 与 sing-box 的 DNSTimeout 一致。间隔更久的独立解析从头计时。
        const val DNS_TIMEOUT_MS = 10_000L
        const val IDLE_MS = 30_000L
        // v1.14.11 每次拨号最长等待 15 秒，期间不重复探测。
        const val PROBE_GAP_MS = 15_000L
    }

    private var selected: String? = null
    private var waitingSince: Long? = null
    private var dnsOnly = false
    private var lastDemand = 0L
    private var checked = false
    private var nextProbeAt = 0L

    // 分组事件和连接事件由 libbox 的不同线程推送。熄屏或手选节点时传 null。
    @Synchronized
    fun watch(node: String?) {
        if (selected == node) return
        selected = node
        waitingSince = null
        checked = false
    }

    /** 全组测速都失败时内核会回到列表第一项。新请求仍卡住才再次寻找已恢复的节点。 */
    @Synchronized
    fun onGroupResult(hasAvailableNode: Boolean) {
        if (!hasAvailableNode) checked = false
    }

    /** DNS 劫持发生在连接跟踪之前。解析成功并走直连时，取消这次等待。 */
    @Synchronized
    fun onDns(now: Long) {
        if (selected != null && (waitingSince == null || dnsOnly)) waitForReply(now, true)
    }

    @Synchronized
    fun onConnect(node: String, now: Long) {
        if (node == selected) {
            waitForReply(now, false)
        } else if (dnsOnly) {
            waitingSince = null
        }
    }

    private fun waitForReply(now: Long, resolving: Boolean) {
        // 有节点测速成功时，单站持续无响应只探测一次。
        if (now - lastDemand >= IDLE_MS) checked = false
        lastDemand = now
        if (checked) return
        val start = waitingSince
        // 代理连接有自己的起点，不能把之前的一次 DNS 预取当作连接耗时。
        if (start == null || (dnsOnly && (!resolving || now - start >= DNS_TIMEOUT_MS))) {
            waitingSince = now
        }
        dnsOnly = resolving
    }

    /** 复用亮屏时的每秒采样。持续发起请求也不能推迟第一条请求的检测时间。 */
    @Synchronized
    fun needsProbe(now: Long, downloaded: Long): Boolean {
        if (downloaded > 0) {
            waitingSince = null
            checked = false
            return false
        }
        val start = waitingSince ?: return false
        // DNS 预取、广告拦截及同一时刻的 A/AAAA 查询都可能没有后续连接。
        // 只在等了 3 秒后仍有 DNS 请求时触发。Android 16 实测超时约 5 秒会再查。
        if (dnsOnly && lastDemand - start < STALL_MS) return false
        if (now - start < STALL_MS || now < nextProbeAt) return false
        waitingSince = null
        checked = true
        nextProbeAt = now + PROBE_GAP_MS
        return true
    }
}
