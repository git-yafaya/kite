package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    @Test fun silentBurstTriggersOnlyOnce() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        recovery.onConnect("A", 2_000)
        assertFalse(recovery.needsProbe(2_999, 0))
        assertTrue(recovery.needsProbe(3_000, 0))
        assertFalse(recovery.needsProbe(25_000, 0))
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
        assertTrue(recovery.needsProbe(3_500, 0))
        assertFalse(recovery.needsProbe(4_000, 1))
        recovery.onConnect("A", 5_000)
        assertFalse(recovery.needsProbe(9_000, 0))
        assertTrue(recovery.needsProbe(18_500, 0))
    }

    @Test fun newDomainsCanStallBeforeAConnectionExists() {
        recovery.watch("A")
        recovery.onDns(0)
        assertFalse(recovery.needsProbe(3_000, 0))
        recovery.onDns(5_000)
        assertTrue(recovery.needsProbe(5_500, 0))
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
        assertTrue(recovery.needsProbe(8_000, 0))
    }

    @Test fun followingAnIsolatedLookupANewFailureCanStillTriggerRecovery() {
        recovery.watch("A")
        recovery.onDns(0)
        recovery.onDns(20_000)
        assertFalse(recovery.needsProbe(20_500, 0))
        recovery.onDns(25_000)
        assertTrue(recovery.needsProbe(25_500, 0))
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
        assertEquals(listOf(3L, 18L, 48L, 108L, 228L, 408L, 588L), sustainedStall(600))
    }

    @Test fun noDelayedProbeAfterRequestsStopAndIdleEndsTheBackoff() {
        sustainedStall(110)
        recovery.onConnect("A", 115_000)
        assertFalse(recovery.needsProbe(228_000, 0))
        recovery.onConnect("A", 229_000)
        assertTrue(recovery.needsProbe(232_000, 0))
    }

    @Test fun downstreamTrafficClearsBackoffButKeepsTheMinimumGap() {
        sustainedStall(110)
        assertFalse(recovery.needsProbe(111_000, 8))
        recovery.onConnect("A", 112_000)
        assertFalse(recovery.needsProbe(122_999, 0))
        assertTrue(recovery.needsProbe(123_000, 0))
    }

    @Test fun nodeChangeClearsBackoff() {
        sustainedStall(110)
        recovery.watch("B")
        recovery.onConnect("B", 121_000)
        assertTrue(recovery.needsProbe(124_000, 0))
    }

    @Test fun totalOutageClearsBackoff() {
        sustainedStall(108)
        recovery.onGroupResult(false)
        assertFalse(recovery.needsProbe(124_000, 0))
        recovery.onConnect("A", 125_000)
        assertTrue(recovery.needsProbe(128_000, 0))
    }

    @Test fun noSuccessfulNodeAllowsAnotherProbeOnlyAfterNewDemand() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        recovery.onGroupResult(false)
        assertFalse(recovery.needsProbe(18_000, 0))
        recovery.onDns(19_000)
        recovery.onDns(24_000)
        assertTrue(recovery.needsProbe(24_500, 0))
        recovery.onGroupResult(false)
        recovery.onConnect("A", 25_000)
        assertFalse(recovery.needsProbe(29_000, 0))
        assertTrue(recovery.needsProbe(39_500, 0))
    }

    @Test fun oneMoreRequestAfterAHealthyProbeDoesNotStartAnotherRound() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        recovery.onGroupResult(true)
        recovery.onConnect("A", 20_000)
        assertFalse(recovery.needsProbe(25_000, 0))
    }

    @Test fun newTrafficCanRevealAnOutageAfterAHealthyProbe() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        recovery.onGroupResult(true)
        for (now in 6_000L..15_000L step 3_000) recovery.onConnect("A", now)
        assertFalse(recovery.needsProbe(17_999, 0))
        assertTrue(recovery.needsProbe(18_000, 0))
    }

    @Test fun continuousDnsRetriesStillCountWhenTheProbeGapEnds() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        recovery.onGroupResult(true)
        for (now in 6_000L..18_000L step 4_000) recovery.onDns(now)
        assertTrue(recovery.needsProbe(18_000, 0))
    }

    @Test fun nextTickCanArriveJustBeforeThePreviousGroupResult() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        for (now in 6_000L..18_000L step 3_000) recovery.onConnect("A", now)
        assertFalse(recovery.needsProbe(18_000, 0))
        recovery.watch("B")
        recovery.onGroupResult(true)
        assertFalse(recovery.needsProbe(19_000, 0))
    }

    @Test fun onePendingConnectionDoesNotHideSubsequentDnsRetries() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        recovery.onGroupResult(true)
        recovery.onConnect("A", 6_000)
        recovery.onDns(8_000)
        recovery.onDns(12_000)
        recovery.onDns(16_000)
        assertTrue(recovery.needsProbe(18_000, 0))
    }

    @Test fun directBrowsingDoesNotKeepProbingOneSilentProxyConnection() {
        assertEquals(listOf(3L), probesWithDirectBrowsing(secondConnection = false))
    }

    @Test fun directLookupsDoNotTurnOneMoreConnectionIntoSustainedProxyDemand() {
        assertEquals(listOf(3L), probesWithDirectBrowsing(secondConnection = true))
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
