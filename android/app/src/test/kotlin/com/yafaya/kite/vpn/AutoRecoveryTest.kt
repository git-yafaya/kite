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

    @Test fun repeatedFailureAtOneSiteIsOneEpisode() {
        recovery.watch("A")
        var probes = 0
        for (i in 0L..300L) {
            if (i % 5 == 0L) recovery.onConnect("A", i * 1_000)
            if (recovery.needsProbe(i * 1_000, 0)) probes++
        }
        assertEquals(1, probes)
        recovery.onConnect("A", 340_000)
        assertTrue(recovery.needsProbe(344_000, 0))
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

    @Test fun healthyGroupDoesNotRearmRepeatedFailureAtOneSite() {
        recovery.watch("A")
        recovery.onConnect("A", 0)
        assertTrue(recovery.needsProbe(3_000, 0))
        recovery.onGroupResult(true)
        recovery.onConnect("A", 20_000)
        assertFalse(recovery.needsProbe(25_000, 0))
    }
}
