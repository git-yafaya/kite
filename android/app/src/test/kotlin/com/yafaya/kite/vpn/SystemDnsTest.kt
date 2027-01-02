package com.yafaya.kite.vpn

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class SystemDnsTest {
    private data class RecordedQuery(
        val network: String,
        val bypassCache: Boolean,
        val callback: DnsQueryCallback,
    )

    private class FakeExchange : DnsExchange {
        @Volatile var cancelAction: (() -> Unit)? = null
        @Volatile var answer: ByteArray? = null
        @Volatile var error: Int? = null
        val writes = AtomicInteger()

        override fun onCancel(action: () -> Unit) {
            cancelAction = action
        }

        override fun rawSuccess(answer: ByteArray) {
            writes.incrementAndGet()
            this.answer = answer
        }

        override fun errorCode(code: Int) {
            writes.incrementAndGet()
            this.error = code
        }
    }

    @Test fun productionScheduleStartsAt200msAndBoundsTotalWait() {
        assertArrayEquals(longArrayOf(200L, 400L, 800L, 1_600L), HEDGED_WAIT_MILLIS)
        assertEquals(3_000L, HEDGED_WAIT_MILLIS.sum())
    }

    @Test fun offlineAtStartFailsImmediatelyWithoutQuerying() {
        var queried = false
        val dns = HedgedDns<String>(
            currentNetwork = { null },
            sendQuery = { _, _, _, _ ->
                queried = true
                ({})
            },
        )
        val ctx = FakeExchange()
        dns.exchange(ctx, byteArrayOf(1, 2))
        assertEquals(SERVER_FAILURE, ctx.error)
        assertEquals(false, queried)
    }

    @Test fun steppedHedgingRecoversFirstPacketLossWithBypassCache() {
        val queries = CopyOnWriteArrayList<RecordedQuery>()
        val cancelled = AtomicInteger()
        val expected = byteArrayOf(0x12, 0x34)
        val dns = HedgedDns(
            currentNetwork = { "wifi" },
            sendQuery = { network, _, bypassCache, callback ->
                val item = RecordedQuery(network, bypassCache, callback)
                queries += item
                if (queries.size == 2) callback.onAnswer(expected, 0)
                ({ cancelled.incrementAndGet() })
            },
            waitMillis = longArrayOf(25L, 60L, 120L, 240L),
            handoverGraceMillis = 25L,
        )
        val ctx = FakeExchange()
        dns.exchange(ctx, byteArrayOf(9))

        assertEquals(2, queries.size)
        assertEquals(false, queries[0].bypassCache)
        assertEquals(true, queries[1].bypassCache)
        assertArrayEquals(expected, ctx.answer)
        assertNull(ctx.error)
        assertEquals(1, ctx.writes.get())
        assertEquals(2, cancelled.get())
    }

    @Test fun handoverFollowsNewNetworkImmediatelyWhenOldNetworkErrors() {
        val activeNetwork = AtomicReference<String?>("wifi")
        val queries = CopyOnWriteArrayList<RecordedQuery>()
        val wifiCancelled = AtomicInteger()
        val cellCancelled = AtomicInteger()
        val expected = byteArrayOf(0x55, 0x66)
        val executor = Executors.newSingleThreadScheduledExecutor()
        try {
            val dns = HedgedDns(
                currentNetwork = activeNetwork::get,
                sendQuery = { network, _, bypassCache, callback ->
                    queries += RecordedQuery(network, bypassCache, callback)
                    if (network == "wifi") {
                        executor.schedule({
                            activeNetwork.set("cell")
                            callback.onError()
                        }, 15L, TimeUnit.MILLISECONDS)
                        ({ wifiCancelled.incrementAndGet() })
                    } else {
                        callback.onAnswer(expected, 0)
                        ({ cellCancelled.incrementAndGet() })
                    }
                },
                waitMillis = longArrayOf(500L, 500L, 500L, 500L),
                handoverGraceMillis = 50L,
            )
            val ctx = FakeExchange()
            val start = System.nanoTime()
            dns.exchange(ctx, byteArrayOf(1))
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start)

            assertArrayEquals(expected, ctx.answer)
            assertNull(ctx.error)
            assertEquals(listOf("wifi" to false, "cell" to false), queries.map { it.network to it.bypassCache })
            assertEquals(1, wifiCancelled.get())
            assertEquals(1, cellCancelled.get())
            assertTrue("切网报错后应立即切到新网络重发, 耗时=${elapsedMs}ms", elapsedMs < 300L)
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun breakBeforeMakeHandoverRecoversWithinGraceAndFailsFastWhenUnrecoverable() {
        val executor = Executors.newSingleThreadScheduledExecutor()
        try {
            // 场景 1: Wi-Fi 断开短暂为 null, 宽限窗口内蜂窝上线, 解析成功
            val recoveringNet = AtomicReference<String?>("wifi")
            val expected = byteArrayOf(7, 8)
            val recoverDns = HedgedDns(
                currentNetwork = recoveringNet::get,
                sendQuery = { network, _, _, callback ->
                    if (network == "wifi") {
                        recoveringNet.set(null)
                        executor.schedule({ recoveringNet.set("cell") }, 15L, TimeUnit.MILLISECONDS)
                        executor.schedule({ callback.onError() }, 5L, TimeUnit.MILLISECONDS)
                    } else {
                        callback.onAnswer(expected, 0)
                    }
                    ({})
                },
                waitMillis = longArrayOf(200L, 200L, 200L, 200L),
                handoverGraceMillis = 50L,
            )
            val recoveredCtx = FakeExchange()
            recoverDns.exchange(recoveredCtx, byteArrayOf(1))
            assertArrayEquals(expected, recoveredCtx.answer)

            // 场景 2: 彻底断网无法恢复, 宽限窗口结束后快速返回 SERVFAIL, 不继续空跑后续轮次
            val lostNet = AtomicReference<String?>("wifi")
            val queryCount = AtomicInteger()
            val lostDns = HedgedDns(
                currentNetwork = lostNet::get,
                sendQuery = { _, _, _, callback ->
                    queryCount.incrementAndGet()
                    lostNet.set(null)
                    executor.schedule({ callback.onError() }, 5L, TimeUnit.MILLISECONDS)
                    ({})
                },
                waitMillis = longArrayOf(300L, 300L, 300L, 300L),
                handoverGraceMillis = 30L,
            )
            val lostCtx = FakeExchange()
            val start = System.nanoTime()
            lostDns.exchange(lostCtx, byteArrayOf(1))
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start)
            assertEquals(SERVER_FAILURE, lostCtx.error)
            assertEquals(1, queryCount.get())
            assertTrue("断网无法恢复应快速失败, 耗时=${elapsedMs}ms", elapsedMs < 250L)
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun unresponsiveResolverTimesOutWithServerFailureAndCancelsAllSignals() {
        val cancelled = AtomicInteger()
        val queries = AtomicInteger()
        val dns = HedgedDns(
            currentNetwork = { "wifi" },
            sendQuery = { _, _, _, _ ->
                queries.incrementAndGet()
                ({ cancelled.incrementAndGet() })
            },
            waitMillis = longArrayOf(15L, 20L, 25L, 30L),
            handoverGraceMillis = 15L,
        )
        val ctx = FakeExchange()
        dns.exchange(ctx, byteArrayOf(3, 4))

        assertEquals(4, queries.get())
        assertEquals(4, cancelled.get())
        assertEquals(SERVER_FAILURE, ctx.error)
        assertEquals(1, ctx.writes.get())
    }

    @Test fun outerCancellationUnblocksImmediatelyWithoutWritingError() {
        val started = CountDownLatch(1)
        val cancelled = AtomicInteger()
        val dns = HedgedDns(
            currentNetwork = { "wifi" },
            sendQuery = { _, _, _, _ ->
                started.countDown()
                ({ cancelled.incrementAndGet() })
            },
            waitMillis = longArrayOf(1_000L, 1_000L),
            handoverGraceMillis = 50L,
        )
        val ctx = FakeExchange()
        val executor = Executors.newSingleThreadExecutor()
        try {
            val future = executor.submit { dns.exchange(ctx, byteArrayOf(5)) }
            assertTrue(started.await(1, TimeUnit.SECONDS))
            ctx.cancelAction!!.invoke()
            future.get(300L, TimeUnit.MILLISECONDS)
            assertEquals(0, ctx.writes.get())
            assertEquals(1, cancelled.get())
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun staleFirstAttemptErrorWakesLaterStepImmediatelyOnHandover() {
        val activeNetwork = AtomicReference<String?>("wifi")
        val queries = CopyOnWriteArrayList<RecordedQuery>()
        val wifiCancelled = AtomicInteger()
        val expected = byteArrayOf(0x21, 0x43)
        val executor = Executors.newSingleThreadScheduledExecutor()
        try {
            val dns = HedgedDns(
                currentNetwork = activeNetwork::get,
                sendQuery = { network, _, bypassCache, callback ->
                    val recorded = RecordedQuery(network, bypassCache, callback)
                    queries += recorded
                    if (network == "wifi") {
                        // 第 0 轮超时进入第 1 轮长等待 (1200ms) 后, 切网且由第 0 轮的旧查询触发 onError
                        if (queries.size == 2) {
                            executor.schedule({
                                activeNetwork.set("5g")
                                queries[0].callback.onError()
                            }, 20L, TimeUnit.MILLISECONDS)
                        }
                        ({ wifiCancelled.incrementAndGet() })
                    } else {
                        callback.onAnswer(expected, 0)
                        ({})
                    }
                },
                waitMillis = longArrayOf(25L, 1_200L, 1_200L, 1_200L),
                handoverGraceMillis = 50L,
            )
            val ctx = FakeExchange()
            val start = System.nanoTime()
            dns.exchange(ctx, byteArrayOf(1))
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start)

            assertArrayEquals(expected, ctx.answer)
            assertNull(ctx.error)
            assertEquals(
                listOf("wifi" to false, "wifi" to true, "5g" to false),
                queries.map { it.network to it.bypassCache },
            )
            assertEquals(2, wifiCancelled.get())
            assertTrue("旧轮次 onError 必须敲响 currentStepWake 立即切网, 耗时=${elapsedMs}ms", elapsedMs < 400L)
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun handoverDuringFinalAttemptStillQueriesNewNetworkWithinTotalBudget() {
        val activeNetwork = AtomicReference<String?>("wifi")
        val queries = CopyOnWriteArrayList<RecordedQuery>()
        val wifiCancelled = AtomicInteger()
        val cellAttempts = AtomicInteger()
        val expected = byteArrayOf(0x7A, 0x7B)
        val executor = Executors.newSingleThreadScheduledExecutor()
        try {
            val dns = HedgedDns(
                currentNetwork = activeNetwork::get,
                sendQuery = { network, _, bypassCache, callback ->
                    val recorded = RecordedQuery(network, bypassCache, callback)
                    queries += recorded
                    if (network == "wifi") {
                        // 走到最后一轮 (attempt == 3) 等待期间发生 Wi-Fi -> 5G 切网并由第 0 轮旧查询报错唤醒
                        if (queries.size == 4) {
                            executor.schedule({
                                activeNetwork.set("5g")
                                queries[0].callback.onError()
                            }, 20L, TimeUnit.MILLISECONDS)
                        }
                        ({ wifiCancelled.incrementAndGet() })
                    } else {
                        // 新 5G 网络首包也丢了, 第二次对冲重发才返回结果
                        if (cellAttempts.incrementAndGet() == 2) {
                            callback.onAnswer(expected, 0)
                        }
                        ({})
                    }
                },
                waitMillis = longArrayOf(20L, 25L, 30L, 1_000L),
                handoverGraceMillis = 50L,
            )
            val ctx = FakeExchange()
            val start = System.nanoTime()
            dns.exchange(ctx, byteArrayOf(2))
            val elapsedMs = TimeUnit.NANOSECONDS.toMillis(System.nanoTime() - start)

            assertArrayEquals(expected, ctx.answer)
            assertNull(ctx.error)
            assertEquals(4, wifiCancelled.get())
            assertEquals(
                listOf(
                    "wifi" to false,
                    "wifi" to true,
                    "wifi" to true,
                    "wifi" to true,
                    "5g" to false,
                    "5g" to true,
                ),
                queries.map { it.network to it.bypassCache },
            )
            assertTrue("末轮切网后应立即查询新网络并完成对冲恢复, 耗时=${elapsedMs}ms", elapsedMs < 500L)
        } finally {
            executor.shutdownNow()
        }
    }

    @Test fun breakBeforeMakeInFinalAttemptSurvivesBurstErrorsFromAllInFlightQueries() {
        val activeNetwork = AtomicReference<String?>("wifi")
        val wifiCallbacks = CopyOnWriteArrayList<DnsQueryCallback>()
        val expected = byteArrayOf(0x33, 0x44)
        val executor = Executors.newSingleThreadScheduledExecutor()
        try {
            val dns = HedgedDns(
                currentNetwork = activeNetwork::get,
                sendQuery = { network, _, _, callback ->
                    if (network == "wifi") {
                        wifiCallbacks += callback
                        if (wifiCallbacks.size == 4) {
                            // 末轮 4 个在途请求同时遇断网连环报错, 蜂窝在宽限期内上线
                            executor.schedule({
                                activeNetwork.set(null)
                                wifiCallbacks.forEach { it.onError() }
                            }, 15L, TimeUnit.MILLISECONDS)
                            executor.schedule({ activeNetwork.set("5g") }, 35L, TimeUnit.MILLISECONDS)
                        }
                    } else {
                        callback.onAnswer(expected, 0)
                    }
                    ({})
                },
                waitMillis = longArrayOf(15L, 15L, 15L, 800L),
                handoverGraceMillis = 80L,
            )
            val ctx = FakeExchange()
            dns.exchange(ctx, byteArrayOf(9))

            assertArrayEquals(expected, ctx.answer)
            assertNull(ctx.error)
            assertEquals(1, ctx.writes.get())
        } finally {
            executor.shutdownNow()
        }
    }
}
