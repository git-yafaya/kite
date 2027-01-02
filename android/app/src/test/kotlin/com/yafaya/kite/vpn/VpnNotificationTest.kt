package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class VpnNotificationTest {
    @Test fun skipsDuplicateIdleAndSameFormattedTextAndResetsOnClose() {
        val deduper = NotificationDeduper()
        deduper.onShow("正在连接", "")

        // 首次连接成功刷新为 0 B/s
        assertEquals("↑ 0 B/s   ↓ 0 B/s", deduper.nextTextIfChanged("自动 · 东京", Bytes(0, 0)))

        // 亮屏静置期间每秒 0 B/s 完全跳过 notify
        repeat(10) {
            assertNull(deduper.nextTextIfChanged("自动 · 东京", Bytes(0, 0)))
        }

        // 速率跨档变化时刷新；微幅波动但格式化展示文本不变时仍跳过 notify
        assertEquals("↑ 0 B/s   ↓ 10.0 KB/s", deduper.nextTextIfChanged("自动 · 东京", Bytes(0, 10_240)))
        assertNull(deduper.nextTextIfChanged("自动 · 东京", Bytes(0, 10_260)))

        // 自动组切换节点导致标题改变时，即使速率为 0 也立即刷新
        assertEquals("↑ 0 B/s   ↓ 10.0 KB/s", deduper.nextTextIfChanged("自动 · 新加坡", Bytes(0, 10_260)))

        // 断开连接 close() 重置缓存后，重新连接同一节点仍能正常发出首条通知
        deduper.reset()
        assertEquals("↑ 0 B/s   ↓ 0 B/s", deduper.nextTextIfChanged("自动 · 新加坡", Bytes(0, 0)))
    }

    @Test fun formatSpeedMatchesDartLabelsAcrossAllUnits() {
        assertEquals("0 B/s", formatSpeed(0))
        assertEquals("1023 B/s", formatSpeed(1023))
        assertEquals("1.0 KB/s", formatSpeed(1024))
        assertEquals("1.5 KB/s", formatSpeed(1536))
        assertEquals("1.0 MB/s", formatSpeed(1024L * 1024L))
        assertEquals("1.0 GB/s", formatSpeed(1024L * 1024L * 1024L))
    }
}
