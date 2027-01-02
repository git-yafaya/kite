package com.yafaya.kite.vpn

/** 新请求长时间收不到响应时触发组测速，节点是否可用仍由 sing-box 判断。时间单位为毫秒。 */
internal class AutoRecovery {
    internal companion object {
        // 2 秒无任何下行字节足以越过单次无线丢包重传 (RTO ~1s + 握手)，同时让死节点首轮切换提速 1 秒以上。
        const val STALL_MS = 2_000L
        // 与 sing-box 的 DNSTimeout 一致。间隔更久的独立解析从头计时。
        const val DNS_TIMEOUT_MS = 10_000L
        const val IDLE_MS = 30_000L
        // v1.14.11 每次拨号最长等待 15 秒，期间不重复探测。
        const val PROBE_GAP_MS = 15_000L
        // 延长到内核默认的组测速周期为止。
        const val MAX_PROBE_GAP_MS = 180_000L
    }

    private var selected: String? = null
    private var connectionSince: Long? = null
    private var lastProxyDemand = 0L
    private var dnsSince: Long? = null
    private var lastDns = 0L
    private val lastDemand get() = if (dnsSince == null) lastProxyDemand else lastDns
    private var lastProbeAt = -PROBE_GAP_MS
    private var retryGap = 0L
    private var awaitingGroup = false

    // 分组事件和连接事件由 libbox 的不同线程推送。熄屏或手选节点时传 null。
    @Synchronized
    fun watch(node: String?) {
        if (selected == node) return
        selected = node
        resetWait()
    }

    // 恢复后取消延长的间隔，保留上次测速时间，避免连续触发。
    private fun resetWait() {
        connectionSince = null
        dnsSince = null
        retryGap = 0L
        awaitingGroup = false
    }

    /** 全组测速都失败时内核会回到列表第一项。新请求仍卡住才再次寻找已恢复的节点。 */
    @Synchronized
    fun onGroupResult(hasAvailableNode: Boolean) {
        awaitingGroup = false
        if (!hasAvailableNode) retryGap = 0L
    }

    /** DNS 劫持发生在连接跟踪之前。单独计时，避免直连查询延长代理连接的等待。 */
    @Synchronized
    fun onDns(now: Long) {
        if (selected == null) return
        val idle = now - lastDemand
        if (idle >= IDLE_MS) resetWait()
        if (dnsSince == null || idle >= DNS_TIMEOUT_MS) dnsSince = now
        lastDns = now
    }

    @Synchronized
    fun onConnect(node: String, now: Long) {
        dnsSince = null
        if (node != selected) return
        if (now - lastProxyDemand >= IDLE_MS) resetWait()
        if (connectionSince == null) connectionSince = now
        lastProxyDemand = now
    }

    /** 首轮连接断流距离满足探测条件还需等待的精确毫秒数；消除 1 秒采样相位抖动，退避期返回 null 交由周期采样兜底。 */
    @Synchronized
    fun nextProbeDelayMs(now: Long): Long? {
        if (selected == null || awaitingGroup || retryGap > 0L) return null
        val connection = connectionSince ?: return null
        val readyAt = maxOf(connection + STALL_MS, lastProbeAt + PROBE_GAP_MS)
        return maxOf(0L, readyAt - now)
    }

    /** 复用亮屏采样或首轮定时检查。持续发起请求也不能推迟第一条请求的检测时间。 */
    @Synchronized
    fun needsProbe(now: Long, downloaded: Long): Boolean {
        if (downloaded > 0 || now - lastDemand >= IDLE_MS) {
            resetWait()
            return false
        }
        // 拨号超时和最小间隔同为 15 秒，采样可能先于分组回调几毫秒到达。
        if (awaitingGroup || now - lastProbeAt < maxOf(PROBE_GAP_MS, retryGap)) return false
        // 有可用节点时，复测需要持续的新请求。单次 DNS 预取或同一时刻的 A/AAAA 查询不算。
        val connection = connectionSince
        val stalled = connection != null && now - connection >= STALL_MS &&
            (retryGap == 0L || lastProxyDemand - connection >= STALL_MS)
        val dns = dnsSince
        val resolving = dns != null && lastDns - dns >= STALL_MS && now - lastDns < DNS_TIMEOUT_MS
        if (!stalled && !resolving) return false

        if (resolving) lastProxyDemand = lastDns
        connectionSince = null
        dnsSince = null
        awaitingGroup = true
        lastProbeAt = now
        // 单站失败时降低测速频率，但不能让这次的成功记录掩盖随后发生的节点断流。
        retryGap = (retryGap * 2).coerceIn(PROBE_GAP_MS, MAX_PROBE_GAP_MS)
        return true
    }
}
