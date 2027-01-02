package com.yafaya.kite.vpn

import android.app.Activity
import io.flutter.plugin.common.EventChannel
import org.junit.Assert.assertEquals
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

    @Test fun repeatedStatusStreamOnListenReplacesPreviousListenerWithoutLeaking() {
        val channel = VpnChannel()
        val firstEvents = mutableListOf<Any?>()
        val secondEvents = mutableListOf<Any?>()
        fun sink(target: MutableList<Any?>) = object : EventChannel.EventSink {
            override fun success(event: Any?) { target += event }
            override fun error(errorCode: String?, errorMessage: String?, errorDetails: Any?) {}
            override fun endOfStream() {}
        }

        val baseline = VpnState.listenerCount
        try {
            channel.onListen(null, sink(firstEvents))
            assertEquals(baseline + 1, VpnState.listenerCount)

            channel.onListen(null, sink(secondEvents))
            assertEquals(baseline + 1, VpnState.listenerCount)

            firstEvents.clear()
            secondEvents.clear()
            VpnState.publish(VpnStatus.starting)
            assertTrue("旧订阅者不应再收到后续状态推送", firstEvents.isEmpty())
            assertEquals(listOf("starting"), secondEvents)
        } finally {
            channel.onCancel(null)
            VpnState.publish(VpnStatus.stopped)
            assertEquals(baseline, VpnState.listenerCount)
        }
    }
}
