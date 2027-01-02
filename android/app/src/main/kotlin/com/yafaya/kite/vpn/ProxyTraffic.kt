package com.yafaya.kite.vpn

internal data class Bytes(val up: Long = 0, val down: Long = 0) {
    operator fun plus(other: Bytes) = Bytes(up + other.up, down + other.down)
    operator fun minus(other: Bytes) = Bytes(up - other.up, down - other.down)
}

internal data class TrafficSample(val speed: Bytes, val total: Bytes)

/** 每个内核实例一份。重载只带走累计值，不带走旧连接或上次的速率。 */
internal class ProxyTraffic(initial: Bytes = Bytes()) {
    private val active = mutableMapOf<String, Bytes>()
    // libbox 的快照还包含最近 1000 条已关闭连接，可能与实时关闭事件重叠。
    private val closed = linkedSetOf<String>()
    private var total = initial
    private var last = initial

    /** 新建、关闭和快照都给绝对值。关闭时把最后一次定时更新之后的字节补齐。 */
    @Synchronized
    fun record(id: String, inbound: String, outboundType: String, bytes: Bytes, ended: Boolean) {
        if (inbound != "tun-in" || outboundType == "direct" || id in closed) return
        val previous = active[id] ?: Bytes()
        total += bytes - previous
        if (ended) {
            active.remove(id)
            if (closed.size == 1000) closed.remove(closed.first())
            closed.add(id)
        } else {
            active[id] = bytes
        }
    }

    @Synchronized
    fun update(id: String, delta: Bytes) {
        val previous = active[id] ?: return
        active[id] = previous + delta
        total += delta
    }

    /** 内核已清理过关闭记录时，关闭事件可能只有 ID。 */
    @Synchronized
    fun forget(id: String) {
        active.remove(id)
    }

    @Synchronized
    fun sample(): TrafficSample {
        val sample = TrafficSample(total - last, total)
        last = total
        return sample
    }

    @get:Synchronized
    val hasActive: Boolean
        get() = active.isNotEmpty()

    @get:Synchronized
    val currentTotal: Bytes
        get() = total

    /** 距上次每秒采样以来尚未结算的下行字节，用于不打乱速率统计的首轮精准断流检查。 */
    @get:Synchronized
    val pendingDown: Long
        get() = total.down - last.down

    /** 重载前补齐活跃连接最后不足一秒的部分。 */
    @Synchronized
    fun finish(snapshot: Map<String, Bytes>): Bytes {
        for ((id, bytes) in snapshot) {
            val previous = active[id] ?: continue
            total += Bytes(maxOf(0, bytes.up - previous.up), maxOf(0, bytes.down - previous.down))
        }
        return total
    }
}
