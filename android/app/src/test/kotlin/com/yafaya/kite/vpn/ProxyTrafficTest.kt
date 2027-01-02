package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProxyTrafficTest {
    @Test fun proxyOnly() {
        val traffic = ProxyTraffic()
        assertFalse(traffic.hasActive)
        traffic.record("a", "tun-in", "hysteria2", Bytes(2, 3), false)
        assertTrue(traffic.hasActive)
        traffic.record("d", "tun-in", "direct", Bytes(100, 300), false)
        traffic.record("x", "exit-in", "vless", Bytes(400, 500), false)
        for (id in listOf("a", "d", "x")) traffic.update(id, Bytes(10, 20))
        assertEquals(TrafficSample(Bytes(12, 23), Bytes(12, 23)), traffic.sample())
        traffic.record("a", "tun-in", "hysteria2", Bytes(17, 35), true)
        assertFalse(traffic.hasActive)
        assertEquals(Bytes(17, 35), traffic.currentTotal)
        traffic.record("d", "tun-in", "direct", Bytes(700, 800), true)
        assertEquals(TrafficSample(Bytes(5, 12), Bytes(17, 35)), traffic.sample())
        assertEquals(TrafficSample(Bytes(), Bytes(17, 35)), traffic.sample())
    }

    @Test fun repeatedSnapshotsAndShortConnections() {
        val traffic = ProxyTraffic()
        repeat(2) {
            traffic.record("a", "tun-in", "vless", Bytes(1, 2), false)
            traffic.record("b", "tun-in", "hysteria2", Bytes(5, 7), true)
        }
        traffic.record("b", "tun-in", "hysteria2", Bytes(5, 7), true)
        traffic.record("a", "tun-in", "vless", Bytes(6, 8), true)
        repeat(1500) { traffic.record("c$it", "tun-in", "vless", Bytes(1, 2), true) }
        assertEquals(Bytes(1511, 3015), traffic.sample().total)
        assertEquals(Bytes(), traffic.sample().speed)
    }

    @Test fun reloadRetainsTotalButDoesNotReplayOldTraffic() {
        val old = ProxyTraffic()
        old.record("proxy", "tun-in", "vless", Bytes(10, 20), false)
        old.record("local", "tun-in", "direct", Bytes(100, 200), false)
        old.record("short", "tun-in", "vless", Bytes(2, 3), true)
        val total = old.finish(mapOf(
            "proxy" to Bytes(16, 24), "local" to Bytes(200, 300), "short" to Bytes(1, 1),
        ))
        val next = ProxyTraffic(total)
        assertEquals(TrafficSample(Bytes(), Bytes(18, 27)), next.sample())
        next.record("new", "tun-in", "vless", Bytes(4, 8), true)
        assertEquals(TrafficSample(Bytes(4, 8), Bytes(22, 35)), next.sample())
        assertEquals(Bytes(), ProxyTraffic().sample().total)
    }

    @Test fun pendingDownInspectsUnsampledBytesWithoutConsumingNextSample() {
        val traffic = ProxyTraffic()
        assertEquals(0L, traffic.pendingDown)
        traffic.record("a", "tun-in", "vless", Bytes(10, 42), false)
        assertEquals(42L, traffic.pendingDown)
        traffic.update("a", Bytes(5, 18))
        assertEquals(60L, traffic.pendingDown)
        // 读取 pendingDown 不改变下一次整秒采样的速率结算
        assertEquals(TrafficSample(Bytes(15, 60), Bytes(15, 60)), traffic.sample())
        assertEquals(0L, traffic.pendingDown)
    }
}
