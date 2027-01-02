// VPN 运行状态, 由服务写入, 平台通道读取和订阅. 只在主线程读写.
package com.yafaya.kite.vpn

import android.os.Handler
import android.os.Looper

/** 名称与 Dart 侧 VpnStatus 一致. */
enum class VpnStatus { stopped, starting, started, stopping }

/** 只实现关心的事件. 注册时不补发, 要当前值就直接读 [VpnState]. */
internal interface VpnListener {
    fun onStatus(status: VpnStatus) {}

    /** 当前节点的显示名变了. 和状态分开, 免得被当成状态变化. */
    fun onNode() {}

    /** 自动组换了节点. */
    fun onAuto(id: String?) {}

    fun onTraffic(sample: TrafficSample) {}
}

internal object VpnState {
    var status = VpnStatus.stopped
        private set

    /** 最近一次启动失败的原始报错, 状态回到 stopped 时随之通知. */
    var lastError: String? = null
        private set

    /** 当前节点的显示名, 没连接或还不知道时为 null. */
    var node: String? = null
        private set

    var autoId: String? = null
        private set
    var traffic: TrafficSample? = null
        private set
    private val listeners = mutableListOf<VpnListener>()
    private val main by lazy { Handler(Looper.getMainLooper()) }

    /** 可在任意线程调用, 切到主线程后更新并通知. */
    fun post(status: VpnStatus, error: String? = null) {
        main.post { publish(status, error) }
    }

    fun publish(status: VpnStatus, error: String? = null) {
        // 通知断开或 onRevoke 可以赶在重载完成之前。旧启动结果不能解锁下一次重载。
        if (this.status == VpnStatus.stopping && status == VpnStatus.started) return
        this.status = status
        lastError = error
        if (status != VpnStatus.started) {
            node = null
            autoId = null
            traffic = null
        }
        notify { onStatus(status) }
    }

    fun postGroup(name: String, selectedAutoId: String?) {
        main.post {
            if (status != VpnStatus.started) return@post
            // 即使通知标题相同，同名节点的选择也可能已经改变。
            if (autoId != selectedAutoId) {
                autoId = selectedAutoId
                notify { onAuto(selectedAutoId) }
            }
            if (node != name) {
                node = name
                notify { onNode() }
            }
        }
    }

    fun postTraffic(sample: TrafficSample) {
        main.post {
            if (status != VpnStatus.started) return@post
            traffic = sample
            notify { onTraffic(sample) }
        }
    }

    fun addListener(listener: VpnListener) {
        if (listener !in listeners) listeners += listener
    }

    fun removeListener(listener: VpnListener) {
        listeners -= listener
    }

    internal val listenerCount: Int
        get() = listeners.size

    // 监听者可能在回调里注销自己
    private fun notify(event: VpnListener.() -> Unit) = listeners.toList().forEach(event)
}
