// VPN 运行状态, 由服务写入, 平台通道读取和订阅. 只在主线程读写.
package com.yafaya.kite.vpn

import android.os.Handler
import android.os.Looper

/** 名称与 Dart 侧 VpnStatus 一致. */
enum class VpnStatus { stopped, starting, started, stopping }

object VpnState {
    var status = VpnStatus.stopped
        private set

    /** 最近一次启动失败的原始报错, 状态回到 stopped 时随之通知. */
    var lastError: String? = null
        private set

    private val listeners = mutableListOf<(VpnStatus) -> Unit>()
    private val main = Handler(Looper.getMainLooper())

    /** 可在任意线程调用, 切到主线程后更新并通知. */
    fun post(status: VpnStatus, error: String? = null) {
        main.post {
            this.status = status
            lastError = error
            listeners.toList().forEach { it(status) }
        }
    }

    fun addListener(listener: (VpnStatus) -> Unit) {
        listeners += listener
    }

    fun removeListener(listener: (VpnStatus) -> Unit) {
        listeners -= listener
    }
}
