package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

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
    }

    @Test fun activeSnapshotAndDeltasAreNotCountedTwice() {
        val batch = FlowBatch()
        batch.open("1", "[2001:db8::1]:443", "direct", "ip_is_private=true", 98)
        val first = batch.drain().single()
        assertEquals("2001:db8::1", first["site"])
        assertEquals(98L, first["bytes"])
        batch.update("1", 7)
        assertEquals(7L, batch.drain().single()["bytes"])
        batch.close("1", 120)
        batch.close("1", 120)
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
        batch.close("download", 200L + 25L * 16_384 + 20)
        assertEquals(20L, batch.drain().single()["bytes"])
    }
}
