package com.yafaya.kite.vpn

import io.flutter.plugin.common.EventChannel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

class FlowBatchTest {
    @Test fun shortConnectionsKeepTheirFinalBytes() {
        val batch = FlowBatch()
        repeat(8) { i ->
            batch.open("$i", "short.example:${8000 + i}", "n1", "", 0)
            batch.close("$i", 123)
        }
        assertEquals(
            mapOf("site" to "short.example", "outbound" to "n1", "rule" to "", "bytes" to 984L),
            batch.drain().single(),
        )
        assertFalse(batch.hasChanges)
        assertFalse(batch.hasActive)
    }

    @Test fun activeSnapshotAndDeltasAreNotCountedTwice() {
        val batch = FlowBatch()
        batch.open("1", "[2001:db8::1]:443", "direct", "ip_is_private=true", 98)
        assertTrue(batch.hasActive)
        val first = batch.drain().single()
        assertEquals("2001:db8::1", first["site"])
        assertEquals(98L, first["bytes"])
        batch.update("1", 7)
        assertEquals(7L, batch.drain().single()["bytes"])
        batch.close("1", 120)
        batch.close("1", 120)
        assertFalse(batch.hasActive)
        assertEquals(15L, batch.drain().single()["bytes"])
    }

    @Test fun newSelectionAndDifferentDirectReasonsStaySeparate() {
        val batch = FlowBatch()
        for ((id, rule) in listOf("n1" to "", "n2" to "", "direct" to "mode", "direct" to "site")) {
            batch.open(id, "192.0.2.1:80", id, rule, 3)
            batch.close(id, null)
        }
        val changes = batch.drain()
        assertEquals(listOf("n1", "n2", "direct", "direct"), changes.map { it["outbound"] })
        assertEquals(listOf("", "", "mode", "site"), changes.map { it["rule"] })
        batch.update("direct", 100)
        batch.close("before-listen", 300)
        assertFalse(batch.hasChanges)
    }

    @Test fun firstSampleAfterScreenOffIncludesOngoingAndCompletedConnections() {
        val batch = FlowBatch()
        batch.open("download", "demo.example:443", "n1", "", 200)
        assertEquals(200L, batch.drain().single()["bytes"])
        repeat(25) { batch.update("download", 16_384) }
        batch.open("short", "demo.example:80", "n1", "", 50)
        batch.close("short", 238)
        assertEquals(25L * 16_384 + 238, batch.drain().single()["bytes"])
        assertFalse(batch.hasChanges)
        assertTrue(batch.hasActive)
        batch.close("download", 200L + 25L * 16_384 + 20)
        assertFalse(batch.hasActive)
        assertEquals(20L, batch.drain().single()["bytes"])
    }

    @Test fun extractSiteHandlesIpv4Ipv6DomainAndPortlessHostsWithoutIntermediateArtifacts() {
        assertEquals("example.com", extractSite("example.com:443"))
        assertEquals("192.0.2.10", extractSite("192.0.2.10:8080"))
        assertEquals("2001:db8::1", extractSite("[2001:db8::1]:443"))
        assertEquals("::1", extractSite("[::1]:53"))
        assertEquals("bare.example", extractSite("bare.example"))
    }

    @Test fun highConcurrencyShortConnectionBurstMergesAcrossGenerations() {
        val batch = FlowBatch()
        batch.open("stream", "cdn.example:443", "n1", "", 100)
        assertEquals(100L, batch.drain().single()["bytes"])

        // 新连接先打开建立新一代桶，旧长连接随后发来增量，二者应合并到同一累加器而不丢字节
        repeat(200) { i ->
            batch.open("burst-$i", "cdn.example:${10_000 + i}", "n1", "", 10)
            batch.update("burst-$i", 20)
            batch.close("burst-$i", 50)
        }
        batch.update("stream", 500)
        assertEquals(200L * 50L + 500L, batch.drain().single()["bytes"])

        batch.update("stream", 300)
        assertEquals(300L, batch.drain().single()["bytes"])
    }

    @Test fun repeatedOnListenClosesPreviousSessionAndAvoidsListenerLeak() {
        class FakeSession : FlowSessionHandle {
            var started = 0
            var closed = 0
            var publishes = 0

            override fun start() {
                started++
            }

            override fun close() {
                closed++
            }

            override fun publishLater() {
                publishes++
            }
        }

        val noOpSink = object : EventChannel.EventSink {
            override fun success(event: Any?) {}
            override fun error(errorCode: String?, errorMessage: String?, errorDetails: Any?) {}
            override fun endOfStream() {}
        }

        val sessions = mutableListOf<FakeSession>()
        val channel = FlowChannel {
            FakeSession().also { sessions += it }
        }
        val baselineListeners = VpnState.listenerCount

        try {
            channel.onListen(null, noOpSink)
            assertEquals(1, sessions.size)
            assertEquals(1, sessions[0].started)
            assertEquals(0, sessions[0].closed)
            assertEquals(baselineListeners + 1, VpnState.listenerCount)

            // 未调用 onCancel 直接重新订阅: 必须先关闭旧会话且不重复堆积 VpnState 监听器
            channel.onListen(null, noOpSink)
            assertEquals(2, sessions.size)
            assertEquals(1, sessions[0].closed)
            assertEquals(1, sessions[1].started)
            assertEquals(0, sessions[1].closed)
            assertEquals(baselineListeners + 1, VpnState.listenerCount)

            channel.onTraffic(TrafficSample(Bytes(10, 20), Bytes(10, 20)))
            assertEquals(0, sessions[0].publishes)
            assertEquals(1, sessions[1].publishes)

            channel.onCancel(null)
            assertEquals(1, sessions[1].closed)
            assertEquals(baselineListeners, VpnState.listenerCount)
        } finally {
            channel.onCancel(null)
        }
    }

    @Test fun concurrentCallbackWritesAndMainThreadDrainsConserveEveryByte() {
        val batch = FlowBatch()
        val pool = Executors.newFixedThreadPool(2)
        val writersDone = AtomicBoolean(false)
        val drainedBytes = AtomicLong(0L)
        val startGate = CountDownLatch(1)
        val totalConnections = 400
        val perConnectionTotal = 100L

        try {
            // 模拟 Go JNI 回调线程同步写入连接事件
            val writer = pool.submit {
                startGate.await(2, TimeUnit.SECONDS)
                for (i in 0 until totalConnections) {
                    val id = "c-$i"
                    batch.open(id, "concurrent.example:${1000 + (i % 8)}", "n1", "rule", 15L)
                    batch.update(id, 25L)
                    batch.update(id, 30L)
                    batch.close(id, perConnectionTotal)
                }
                writersDone.set(true)
            }
            // 模拟主线程并发读取 hasChanges 并 drain()
            val drainer = pool.submit {
                startGate.await(2, TimeUnit.SECONDS)
                while (!writersDone.get() || batch.hasChanges) {
                    if (batch.hasChanges) {
                        for (item in batch.drain()) {
                            drainedBytes.addAndGet(item["bytes"] as Long)
                        }
                    }
                }
            }
            startGate.countDown()
            writer.get(5, TimeUnit.SECONDS)
            drainer.get(5, TimeUnit.SECONDS)
            for (item in batch.drain()) {
                drainedBytes.addAndGet(item["bytes"] as Long)
            }

            assertEquals(totalConnections * perConnectionTotal, drainedBytes.get())
            assertFalse(batch.hasChanges)
            assertFalse(batch.hasActive)
        } finally {
            pool.shutdownNow()
        }
    }
}
