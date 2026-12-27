package com.yafaya.kite.vpn

import android.app.Activity
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class VpnChannelTest {
    @Test fun restoredPermissionResultWithoutDartCallerIsConsumed() {
        // 系统把旧进程发起的 VPN 确认结果交给了新建的通道。
        for (result in listOf(Activity.RESULT_CANCELED, Activity.RESULT_OK)) {
            assertTrue(VpnChannel().onActivityResult(0x4b49, result, null))
        }
    }

    @Test fun unrelatedActivityResultIsNotConsumed() {
        assertFalse(VpnChannel().onActivityResult(0x4b42, Activity.RESULT_OK, null))
    }
}
