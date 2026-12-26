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

    /** 当前节点的显示名, 没连接或还不知道时为 null. */
    var node: String? = null
        private set

    /** 节点名变化时通知. 只有控制中心的开关用, 和状态分开, 免得被当成状态变化. */
    var onNodeChange: (() -> Unit)? = null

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

    fun postNode(node: String?) {
        main.post {
            this.node = node
            onNodeChange?.invoke()
        }
    }

    fun addListener(listener: (VpnStatus) -> Unit) {
        listeners += listener
    }

    fun removeListener(listener: (VpnStatus) -> Unit) {
        listeners -= listener
    }
}
