package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AutoRecoveryTest {
    private val recovery = AutoRecovery()

    @Test fun idleAndHealthyTrafficDoNotProbe() {
        recovery.watch("A")
        assertFalse(recovery.needsProbe(60_000, 0))
        recovery.onConnect("A", 61_000)
        assertFalse(recovery.needsProbe(62_000, 40))
        assertFalse(recovery.needsProbe(70_000, 0))
    }

    @Test fun silentBurstTriggersOnlyOnceAtTwoSeconds() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        recovery.onConnect("A", 1_500)
        assertFalse(recovery.needsProbe(1_999, 0))
        assertTrue(recovery.needsProbe(2_000, 0))
        assertFalse(recovery.needsProbe(25_000, 0))
    }

    @Test fun firstRoundNextProbeDelayEliminatesOneSecondSamplingJitter() {
        assertNull(recovery.nextProbeDelayMs(0))
        recovery.watch("A")
        assertNull(recovery.nextProbeDelayMs(0))

        // 首轮新连接在 1050ms 建立时，精确返回剩余毫秒数（无需苦等下一个整秒 tick）
        recovery.onConnect("A", 1_050)
        assertEquals(2_000L, recovery.nextProbeDelayMs(1_050))
        assertEquals(950L, recovery.nextProbeDelayMs(2_100))
        assertEquals(0L, recovery.nextProbeDelayMs(3_050))
        assertTrue(recovery.needsProbe(3_050, 0))

        // 等待组测速回调或处于退避期时不再额外预约定时任务
        assertNull(recovery.nextProbeDelayMs(3_100))
        recovery.onGroupResult(true)
        recovery.onConnect("A", 4_000)
        assertNull(recovery.nextProbeDelayMs(4_000))

        // 下行恢复会清除退避，但首轮定时仍严格遵守 15 秒最小探测间隔 (3_050 + 15_000 = 18_050)
        assertFalse(recovery.needsProbe(5_000, 64))
        recovery.onConnect("A", 6_000)
        assertEquals(12_050L, recovery.nextProbeDelayMs(6_000))
    }

    @Test fun changingNodesAndScreenOffCancelPendingChecks() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        recovery.watch("B")
        recovery.onConnect("A", 1_000)
        assertFalse(recovery.needsProbe(6_000, 0))
        recovery.onConnect("B", 7_000)
        recovery.watch(null)
        recovery.onConnect("B", 8_000)
        recovery.watch("B")
        assertFalse(recovery.needsProbe(20_000, 0))
    }

    @Test fun groupRefreshDoesNotPostponeOrRepeatProbe() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        recovery.watch("A")
        assertTrue(recovery.needsProbe(2_500, 0))
        assertFalse(recovery.needsProbe(3_000, 1))
        recovery.onConnect("A", 4_000)
        assertFalse(recovery.needsProbe(9_000, 0))
        assertTrue(recovery.needsProbe(17_500, 0))
    }

    @Test fun newDomainsCanStallBeforeAConnectionExists() {
        recovery.watch("A")
        recovery.onDns(0)
        assertFalse(recovery.needsProbe(2_000, 0))
        recovery.onDns(2_000)
        assertTrue(recovery.needsProbe(2_500, 0))
        recovery.onDns(10_000)
        recovery.onDns(15_000)
        assertFalse(recovery.needsProbe(25_000, 0))
    }

    @Test fun isolatedLookupsAndParallelAddressQueriesDoNotProbe() {
        recovery.watch("A")
        for (i in 0L..300L) {
            if (i % 35 == 0L) {
                recovery.onDns(i * 1_000)
                recovery.onDns(i * 1_000 + 1)
            }
            assertFalse(recovery.needsProbe(i * 1_000 + 500, 0))
        }
    }

    @Test fun previousDnsDoesNotAgeANewConnectionOrPostponeItsProbe() {
        recovery.watch("A")
        recovery.onDns(0)
        recovery.onConnect("A", 5_000)
        assertFalse(recovery.needsProbe(5_500, 0))
        recovery.onDns(6_000)
        assertFalse(recovery.needsProbe(6_999, 0))
        assertTrue(recovery.needsProbe(7_000, 0))
    }

    @Test fun followingAnIsolatedLookupANewFailureCanStillTriggerRecovery() {
        recovery.watch("A")
        recovery.onDns(0)
        recovery.onDns(20_000)
        assertFalse(recovery.needsProbe(20_500, 0))
        recovery.onDns(22_500)
        assertTrue(recovery.needsProbe(23_000, 0))
    }

    @Test fun resolvedDirectDestinationsAndDisabledAutoDoNotProbe() {
        recovery.watch("A")
        recovery.onDns(0)
        recovery.onConnect("direct", 200)
        assertFalse(recovery.needsProbe(5_000, 0))
        recovery.watch(null)
        recovery.onDns(10_000)
        assertFalse(recovery.needsProbe(20_000, 0))
    }

    @Test fun blockedLookupsMixedWithDirectBrowsingDoNotProbe() {
        recovery.watch("A")
        // 每两秒访问一个直连网址，随后还有一次被拦截、没有后续连接的广告查询。
        for (now in 0L until 60_000L step 2_000) {
            recovery.onDns(now)
            recovery.onDns(now + 2)
            recovery.onConnect("direct", now + 100)
            recovery.onDns(now + 360)
            assertFalse(recovery.needsProbe(now + 500, 0))
            assertFalse(recovery.needsProbe(now + 1_500, 0))
        }
    }

    private fun sustainedStall(seconds: Long) = buildList {
        recovery.watch("A")
        for (i in 0L..seconds) {
            if (i % 5 == 0L) recovery.onConnect("A", i * 1_000)
            if (recovery.needsProbe(i * 1_000, 0)) {
                add(i)
                recovery.onGroupResult(true)
            }
        }
    }

    @Test fun repeatedFailureWithHealthyNodesBacksOffToThreeMinutes() {
        assertEquals(listOf(2L, 17L, 47L, 107L, 227L, 407L, 587L), sustainedStall(600))
    }

    @Test fun noDelayedProbeAfterRequestsStopAndIdleEndsTheBackoff() {
        sustainedStall(110)
        recovery.onConnect("A", 115_000)
        assertFalse(recovery.needsProbe(227_000, 0))
        recovery.onConnect("A", 229_000)
        assertTrue(recovery.needsProbe(231_000, 0))
    }

    @Test fun downstreamTrafficClearsBackoffButKeepsTheMinimumGap() {
        sustainedStall(110)
        assertFalse(recovery.needsProbe(111_000, 8))
        recovery.onConnect("A", 112_000)
        assertFalse(recovery.needsProbe(121_999, 0))
        assertTrue(recovery.needsProbe(122_000, 0))
    }

    @Test fun nodeChangeClearsBackoff() {
        sustainedStall(110)
        recovery.watch("B")
        recovery.onConnect("B", 121_000)
        assertTrue(recovery.needsProbe(123_000, 0))
    }

    @Test fun totalOutageClearsBackoff() {
        sustainedStall(107)
        recovery.onGroupResult(false)
        assertFalse(recovery.needsProbe(123_000, 0))
        recovery.onConnect("A", 125_000)
        assertTrue(recovery.needsProbe(127_000, 0))
    }

    @Test fun noSuccessfulNodeAllowsAnotherProbeOnlyAfterNewDemand() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(2_000, 0))
        recovery.onGroupResult(false)
        assertFalse(recovery.needsProbe(17_000, 0))
        recovery.onDns(18_000)
        recovery.onDns(20_000)
        assertTrue(recovery.needsProbe(20_500, 0))
        recovery.onGroupResult(false)
        recovery.onConnect("A", 21_000)
        assertFalse(recovery.needsProbe(25_000, 0))
        assertTrue(recovery.needsProbe(35_500, 0))
    }

    @Test fun oneMoreRequestAfterAHealthyProbeDoesNotStartAnotherRound() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(2_000, 0))
        recovery.onGroupResult(true)
        recovery.onConnect("A", 20_000)
        assertFalse(recovery.needsProbe(25_000, 0))
    }

    @Test fun newTrafficCanRevealAnOutageAfterAHealthyProbe() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(2_000, 0))
        recovery.onGroupResult(true)
        for (now in 5_000L..14_000L step 3_000) recovery.onConnect("A", now)
        assertFalse(recovery.needsProbe(16_999, 0))
        assertTrue(recovery.needsProbe(17_000, 0))
    }

    @Test fun continuousDnsRetriesStillCountWhenTheProbeGapEnds() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(2_000, 0))
        recovery.onGroupResult(true)
        for (now in 5_000L..17_000L step 4_000) recovery.onDns(now)
        assertTrue(recovery.needsProbe(17_000, 0))
    }

    @Test fun nextTickCanArriveJustBeforeThePreviousGroupResult() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(2_000, 0))
        for (now in 5_000L..17_000L step 3_000) recovery.onConnect("A", now)
        assertFalse(recovery.needsProbe(17_000, 0))
        recovery.watch("B")
        recovery.onGroupResult(true)
        assertFalse(recovery.needsProbe(18_000, 0))
    }

    @Test fun onePendingConnectionDoesNotHideSubsequentDnsRetries() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(2_000, 0))
        recovery.onGroupResult(true)
        recovery.onConnect("A", 5_000)
        recovery.onDns(7_000)
        recovery.onDns(11_000)
        recovery.onDns(15_000)
        assertTrue(recovery.needsProbe(17_000, 0))
    }

    @Test fun directBrowsingDoesNotKeepProbingOneSilentProxyConnection() {
        assertEquals(listOf(2L), probesWithDirectBrowsing(secondConnection = false))
    }

    @Test fun directLookupsDoNotTurnOneMoreConnectionIntoSustainedProxyDemand() {
        assertEquals(listOf(2L), probesWithDirectBrowsing(secondConnection = true))
    }

    private fun probesWithDirectBrowsing(secondConnection: Boolean): List<Long> {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        val probes = mutableListOf<Long>()
        for (second in 1L..300) {
            val now = second * 1_000
            if (secondConnection && second == 6L) recovery.onConnect("A", now)
            if (second % 4 == 0L) {
                recovery.onDns(now - 100)
                recovery.onConnect("direct", now)
            }
            if (recovery.needsProbe(now, 0)) {
                probes += second
                recovery.onGroupResult(true)
            }
        }
        return probes
    }
}
