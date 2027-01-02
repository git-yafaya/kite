package com.yafaya.kite.vpn

/** 单次切片提取主机或去方括号的 IPv6 字面量，避免产生中间字符串分配。 */
internal fun extractSite(destination: String): String {
    val colon = destination.lastIndexOf(':')
    val end = if (colon >= 0) colon else destination.length
    if (end >= 2 && destination[0] == '[' && destination[end - 1] == ']') {
        return destination.substring(1, end - 1)
    }
    return if (colon >= 0) destination.substring(0, end) else destination
}

/** 一次流量去向订阅只保留活跃连接和还未发给 Flutter 的增量。 */
internal class FlowBatch {
    private data class Route(val site: String, val outbound: String, val rule: String)
    private class Accumulator(val route: Route, var generation: Long, var bytes: Long)
    private class Active(var acc: Accumulator, var bytes: Long)

    private val active = HashMap<String, Active>()
    private val pending = LinkedHashMap<Route, Accumulator>()
    private var generation = 0L

    @Volatile var hasChanges = false
        private set

    @Volatile var hasActive = false
        private set

    @Synchronized
    fun open(id: String, destination: String, outbound: String, rule: String, bytes: Long) {
        // displayDestination 已优先使用嗅探到的域名，端口不参与分组。
        val route = Route(extractSite(destination), outbound, rule)
        val existing = pending[route]
        val acc = if (existing != null) {
            existing.bytes += bytes
            existing
        } else {
            Accumulator(route, generation, bytes).also {
                pending[route] = it
                hasChanges = true
            }
        }
        active[id] = Active(acc, bytes)
        hasActive = true
    }

    @Synchronized
    fun update(id: String, delta: Long) {
        if (delta == 0L) return
        val connection = active[id] ?: return
        connection.bytes += delta
        connection.acc = addToPending(connection.acc, delta)
    }

    @Synchronized
    fun close(id: String, total: Long?) {
        val connection = active.remove(id) ?: return
        hasActive = active.isNotEmpty()
        // 关闭时内核给的是总量，补上最后一次更新以后的字节。
        if (total != null && total != connection.bytes) {
            addToPending(connection.acc, total - connection.bytes)
        }
    }

    private fun addToPending(acc: Accumulator, delta: Long): Accumulator {
        if (acc.generation == generation) {
            acc.bytes += delta
            return acc
        }
        val current = pending[acc.route]
        if (current != null) {
            current.bytes += delta
            return current
        }
        acc.generation = generation
        acc.bytes = delta
        pending[acc.route] = acc
        hasChanges = true
        return acc
    }

    @Synchronized
    fun drain(): List<Map<String, Any>> {
        if (pending.isEmpty()) return emptyList()
        val changes = ArrayList<Map<String, Any>>(pending.size)
        for (acc in pending.values) {
            val route = acc.route
            changes.add(
                HashMap<String, Any>(6).apply {
                    put("site", route.site)
                    put("outbound", route.outbound)
                    put("rule", route.rule)
                    put("bytes", acc.bytes)
                },
            )
        }
        pending.clear()
        generation++
        hasChanges = false
        return changes
    }
}
