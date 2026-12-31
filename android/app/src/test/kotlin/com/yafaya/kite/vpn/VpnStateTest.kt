package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Test

class VpnStateTest {
    @Test fun stopWinsOverReloadCompletion() {
        val delivered = mutableListOf<VpnStatus>()
        val listener = object : VpnListener {
            override fun onStatus(status: VpnStatus) {
                delivered += status
            }
        }
        VpnState.addListener(listener)
        try {
            VpnState.publish(VpnStatus.starting)
            VpnState.publish(VpnStatus.stopping)
            VpnState.publish(VpnStatus.started)
            VpnState.publish(VpnStatus.stopped)
            assertEquals(listOf(VpnStatus.starting, VpnStatus.stopping, VpnStatus.stopped), delivered)
            VpnState.publish(VpnStatus.starting)
            VpnState.publish(VpnStatus.started)
            assertEquals(VpnStatus.started, delivered.last())
        } finally {
            VpnState.removeListener(listener)
            VpnState.publish(VpnStatus.stopped)
        }
    }
}
