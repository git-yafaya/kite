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
        // 重复注册同一实例（例如部分 ROM 磁贴连续回调两次 onStartListening）不应导致重复推送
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
