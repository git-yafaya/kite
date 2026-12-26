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

    var autoId: String? = null
        private set
    private val autoListeners = mutableListOf<(String?) -> Unit>()
    private val trafficListeners = mutableListOf<(TrafficSample) -> Unit>()
    private var traffic: TrafficSample? = null
    private val listeners = mutableListOf<(VpnStatus) -> Unit>()
    private val main by lazy { Handler(Looper.getMainLooper()) }

    /** 可在任意线程调用, 切到主线程后更新并通知. */
    fun post(status: VpnStatus, error: String? = null) {
        main.post { publish(status, error) }
    }

    internal fun publish(status: VpnStatus, error: String? = null) {
        // 通知断开或 onRevoke 可以赶在重载完成之前。旧启动结果不能解锁下一次重载。
        if (this.status == VpnStatus.stopping && status == VpnStatus.started) return
        this.status = status
        lastError = error
        if (status != VpnStatus.started) {
            node = null
            autoId = null
            traffic = null
        }
        listeners.toList().forEach { it(status) }
    }

    fun postGroup(name: String, selectedAutoId: String?) {
        main.post {
            if (status != VpnStatus.started) return@post
            // 即使通知标题相同，同名节点的选择也可能已经改变。
            if (autoId != selectedAutoId) {
                autoId = selectedAutoId
                autoListeners.toList().forEach { it(selectedAutoId) }
            }
            if (node != name) {
                node = name
                onNodeChange?.invoke()
            }
        }
    }

    fun addAutoListener(listener: (String?) -> Unit) {
        autoListeners += listener
        autoId?.let(listener)
    }

    fun removeAutoListener(listener: (String?) -> Unit) {
        autoListeners -= listener
    }

    internal fun postTraffic(sample: TrafficSample) {
        main.post {
            if (status != VpnStatus.started) return@post
            traffic = sample
            trafficListeners.toList().forEach { it(sample) }
        }
    }

    internal fun addTrafficListener(listener: (TrafficSample) -> Unit) {
        trafficListeners += listener
        traffic?.let(listener)
    }

    internal fun removeTrafficListener(listener: (TrafficSample) -> Unit) {
        trafficListeners -= listener
    }

    fun addListener(listener: (VpnStatus) -> Unit) {
        listeners += listener
    }

    fun removeListener(listener: (VpnStatus) -> Unit) {
        listeners -= listener
    }
}
