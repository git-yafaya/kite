package com.yafaya.kite.vpn

import io.nekohasekai.libbox.ConnectionEvents
import org.junit.Assert.assertEquals
import org.junit.Test

class CommandEventsTest {
    @Test fun detachedMonitorNoLongerReceivesCallbacks() {
        val modes = mutableListOf<String>()
        val callbacks = CommandEvents(object : CommandEvents.Listener {
            override fun writeConnectionEvents(events: ConnectionEvents) {}
            override fun updateClashMode(newMode: String) { modes += newMode }
        })
        callbacks.updateClashMode("Rule")
        callbacks.detach()
        callbacks.updateClashMode("Direct")
        assertEquals(listOf("Rule"), modes)
    }
}
