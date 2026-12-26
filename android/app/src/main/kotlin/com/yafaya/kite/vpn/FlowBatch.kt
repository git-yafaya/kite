package com.yafaya.kite.vpn

/** 一次流量去向订阅只保留活跃连接和还未发给 Flutter 的增量。 */
internal class FlowBatch {
    private data class Route(val site: String, val outbound: String, val rule: String)
    private data class Active(val route: Route, var bytes: Long)

    private val active = mutableMapOf<String, Active>()
    private val pending = mutableMapOf<Route, Long>()
    val hasChanges get() = pending.isNotEmpty()

    fun open(id: String, destination: String, outbound: String, rule: String, bytes: Long) {
        // displayDestination 已优先使用嗅探到的域名，端口不参与分组。
        val site = destination.substringBeforeLast(':').removeSurrounding("[", "]")
        val route = Route(site, outbound, rule)
        active[id] = Active(route, bytes)
        add(route, bytes)
    }

    fun update(id: String, delta: Long) {
        val connection = active[id] ?: return
        if (delta == 0L) return
        connection.bytes += delta
        add(connection.route, delta)
    }

    fun close(id: String, total: Long?) {
        val connection = active.remove(id) ?: return
        // 关闭时内核给的是总量，补上最后一次更新以后的字节。
        if (total != null && total != connection.bytes) add(connection.route, total - connection.bytes)
    }

    private fun add(route: Route, bytes: Long) {
        pending[route] = (pending[route] ?: 0L) + bytes
    }

    fun drain(): List<Map<String, Any>> {
        val changes = pending.map { (route, bytes) ->
            mapOf("site" to route.site, "outbound" to route.outbound, "rule" to route.rule, "bytes" to bytes)
        }
        pending.clear()
        return changes
    }
}
