package com.yafaya.kite.vpn

/** 亮屏和退出 Doze 的广播没有固定先后次序。每次读取当前状态，内核与采样各自切换。 */
internal class VpnPower(
    private val setIdle: (Boolean) -> Unit,
    private val setSampling: (Boolean) -> Unit,
) {
    private var idle = false
    private var sampling = false

    fun sync(interactive: Boolean, deviceIdle: Boolean) {
        if (idle != deviceIdle) {
            idle = deviceIdle
            setIdle(idle)
        }
        // 维护窗口中内核可以处理请求，但屏幕仍关着，不恢复采样和自动组额外测速。
        val active = interactive && !deviceIdle
        if (sampling != active) {
            sampling = active
            setSampling(active)
        }
    }
}
