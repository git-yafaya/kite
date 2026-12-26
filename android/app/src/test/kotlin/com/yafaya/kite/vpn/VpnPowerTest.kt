package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Test

class VpnPowerTest {
    private val events = mutableListOf<String>()
    private val power = VpnPower(
        setIdle = { events += if (it) "idle" else "wake" },
        setSampling = { events += if (it) "start" else "stop" },
    )

    @Test fun ordinaryScreenOffDoesNotPauseTheKernel() {
        power.sync(interactive = true, deviceIdle = false)
        power.sync(interactive = false, deviceIdle = false)
        assertEquals(listOf("start", "stop"), events)
    }

    @Test fun maintenanceWhileAsleepOnlyWakesTheKernel() {
        power.sync(interactive = false, deviceIdle = true)
        power.sync(interactive = false, deviceIdle = false)
        power.sync(interactive = false, deviceIdle = true)
        assertEquals(listOf("idle", "wake", "idle"), events)
    }

    @Test fun restartWhileIdleAndEitherOrderOfWakeBroadcasts() {
        for (screenFirst in listOf(true, false)) {
            events.clear()
            power.sync(interactive = false, deviceIdle = true)
            power.sync(interactive = screenFirst, deviceIdle = screenFirst)
            power.sync(interactive = true, deviceIdle = false)
            assertEquals(listOf("idle", "wake", "start"), events)
            power.sync(interactive = false, deviceIdle = false)
        }
    }
}
