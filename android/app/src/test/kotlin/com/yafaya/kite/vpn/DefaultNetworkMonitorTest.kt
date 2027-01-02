package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class DefaultNetworkMonitorTest {
    private data class InterfaceEvent(
        val name: String,
        val index: Int,
        val isExpensive: Boolean,
        val isConstrained: Boolean,
    )

    @Test fun lateOnLostFromOldNetworkDoesNotClearNewNetwork() {
        val interfaces = mutableListOf<InterfaceEvent>()
        val underlying = mutableListOf<String?>()
        val indices = mapOf("wlan0" to 30, "rmnet_data0" to 12)
        val tracker = DefaultInterfaceTracker<String>(
            resolveIndex = indices::get,
            onInterfaceChanged = { name, index, expensive, constrained ->
                interfaces += InterfaceEvent(name, index, expensive, constrained)
            },
            onNetworkChanged = underlying::add,
        )

        tracker.start("wifi", "wlan0", initialExpensive = false, initialConstrained = false)
        assertEquals("wifi", tracker.network)

        // 先切到蜂窝, 旧 Wi-Fi 的 onLost 滞后到达
        tracker.onAvailable("cell")
        tracker.onCapabilitiesChanged("cell", expensive = true, constrained = false)
        tracker.onLinkPropertiesChanged("cell", "rmnet_data0")
        tracker.onLost("wifi")

        assertEquals("cell", tracker.network)
        assertEquals(listOf("wifi", "cell"), underlying)
        assertEquals(
            listOf(
                InterfaceEvent("wlan0", 30, isExpensive = false, isConstrained = false),
                InterfaceEvent("rmnet_data0", 12, isExpensive = true, isConstrained = false),
            ),
            interfaces,
        )

        // 当前蜂窝真正断开时才通知断网
        tracker.onLost("cell")
        assertNull(tracker.network)
        assertEquals(listOf("wifi", "cell", null), underlying)
        assertEquals(InterfaceEvent("", -1, isExpensive = false, isConstrained = false), interfaces.last())
    }

    @Test fun deduplicatesStartupReplayAndCapabilitiesUpdatesWithoutRedundantLookup() {
        var lookupCount = 0
        val interfaces = mutableListOf<InterfaceEvent>()
        val underlying = mutableListOf<String?>()
        val tracker = DefaultInterfaceTracker<String>(
            resolveIndex = { name ->
                lookupCount++
                if (name == "wlan0") 30 else null
            },
            onInterfaceChanged = { name, index, expensive, constrained ->
                interfaces += InterfaceEvent(name, index, expensive, constrained)
            },
            onNetworkChanged = underlying::add,
        )

        tracker.start("wifi", "wlan0", initialExpensive = false, initialConstrained = false)
        // Android 注册回调后的首次重放与后续信号强度/路由刷新
        tracker.onAvailable("wifi")
        repeat(5) {
            tracker.onCapabilitiesChanged("wifi", expensive = false, constrained = false)
            tracker.onLinkPropertiesChanged("wifi", "wlan0")
        }

        assertEquals(1, lookupCount)
        assertEquals(1, interfaces.size)
        assertEquals(listOf("wifi"), underlying)

        // 开启省流量或变为计费热点时, 复用已缓存网卡序号并上报最新属性
        tracker.onCapabilitiesChanged("wifi", expensive = true, constrained = true)
        assertEquals(1, lookupCount)
        assertEquals(
            listOf(
                InterfaceEvent("wlan0", 30, isExpensive = false, isConstrained = false),
                InterfaceEvent("wlan0", 30, isExpensive = true, isConstrained = true),
            ),
            interfaces,
        )

        // 内核重载 stop 时不发出虚假的底层断网通知
        tracker.stop()
        assertNull(tracker.network)
        assertEquals(listOf("wifi"), underlying)
    }
}
