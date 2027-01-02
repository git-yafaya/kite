// 每次内核启动只订阅一次。熄屏暂停界面采样，连接事件继续结算，避免丢失短连接。
package com.yafaya.kite.vpn

import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import android.os.SystemClock
import android.util.Log
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.ConnectionEvents
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OutboundGroup
import io.nekohasekai.libbox.OutboundGroupIterator
import org.json.JSONObject
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

internal class VpnMonitor(
    private val service: Service,
    server: CommandServer,
    private val notification: VpnNotification,
    private val names: Map<String, String>,
    previous: Bytes,
    private val clashController: String,
    private val clashSecret: String,
) : CommandEvents.Listener {
    private val traffic = ProxyTraffic(previous)
    private val recovery = AutoRecovery()
    private var autoNode: String? = null
    private var directMode = false
    private val callbacks = CommandEvents(this)
    private val client = Libbox.newCommandClient(callbacks, CommandClientOptions().apply {
        addCommand(Libbox.CommandConnections)
        addCommand(Libbox.CommandGroup)
        addCommand(Libbox.CommandClashMode)
    })
    private var ticker: ScheduledFuture<*>? = null
    private var probeCheck: ScheduledFuture<*>? = null
    @Volatile private var closed = false
    private var receiverRegistered = false
    private var title = "已连接"
    private var speed = Bytes()

    private val power = service.getSystemService(PowerManager::class.java)
    private val powerState = VpnPower(
        setIdle = { if (it) server.pause() else server.wake() },
        setSampling = { if (it) startSampling() else stopSampling() },
    )
    private val powerEvents = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = kernelThread.execute(::syncPower)
    }

    private fun syncPower() {
        if (!closed) powerState.sync(power.isInteractive, power.isDeviceIdleMode)
    }

    fun start() {
        try {
            client.connect()
            service.registerReceiver(powerEvents, IntentFilter(Intent.ACTION_SCREEN_ON).apply {
                addAction(Intent.ACTION_SCREEN_OFF)
                addAction(PowerManager.ACTION_DEVICE_IDLE_MODE_CHANGED)
            })
            receiverRegistered = true
        } catch (e: Exception) {
            // start 成功后服务才会持有这个监测器，失败时由这里释放客户端。
            callbacks.detach()
            if (receiverRegistered) {
                runCatching { service.unregisterReceiver(powerEvents) }
                receiverRegistered = false
            }
            client.disconnect()
            throw e
        }
        // 重载会换一个内核实例。等服务发出 started 再同步当前待机状态和首帧流量。
        kernelThread.execute(::syncPower)
    }

    private fun startSampling() {
        // 熄屏期间的字节属于总量，不应全部画成亮屏后第一秒的速度。
        publish(TrafficSample(Bytes(), traffic.sample().total))
        ticker = kernelThread.scheduleAtFixedRate({
            val sample = traffic.sample()
            publish(sample)
            probeIfNeeded(sample.speed.down)
        }, 1, 1, TimeUnit.SECONDS)
        syncRecovery()
    }

    private fun stopSampling() {
        ticker?.cancel(false)
        ticker = null
        probeCheck?.cancel(false)
        probeCheck = null
        syncRecovery()
    }

    private fun probeIfNeeded(downloaded: Long) {
        if (closed || ticker == null) return
        if (recovery.needsProbe(SystemClock.elapsedRealtime(), downloaded)) {
            try {
                client.urlTest("auto")
            } catch (e: Exception) {
                // 请求未发出，不会收到这次测速的分组回调。
                recovery.onGroupResult(false)
                Log.w("Kite", "自动组测速请求失败", e)
            }
        }
    }

    /** 首条新连接进入静默等待时预约一次到点检查，消除最多近 1 秒的采样周期对齐延迟。 */
    private fun scheduleFirstStallCheck() {
        val now = SystemClock.elapsedRealtime()
        val delayMs = recovery.nextProbeDelayMs(now) ?: return
        kernelThread.execute {
            if (closed || ticker == null) return@execute
            val active = probeCheck
            if (active != null && !active.isDone) return@execute
            val latestDelay = recovery.nextProbeDelayMs(SystemClock.elapsedRealtime()) ?: delayMs
            probeCheck = kernelThread.schedule({
                probeCheck = null
                probeIfNeeded(traffic.pendingDown)
            }, latestDelay, TimeUnit.MILLISECONDS)
        }
    }

    private fun syncRecovery() {
        recovery.watch(if (ticker != null && !directMode && names.size > 1) autoNode else null)
    }

    private fun publish(sample: TrafficSample) {
        speed = sample.speed
        VpnState.postTraffic(sample)
        notification.render(title, speed)
    }

    /** 重载前用当前实例自身的端口与密钥获取未满一秒的活跃连接尾量；查询异常时降级保留已结算总量，绝不阻断重载。 */
    fun finish(): Bytes {
        if (!traffic.hasActive) return traffic.currentTotal
        return try {
            val http = Libbox.newHTTPClient()
            try {
                val request = http.newRequest()
                request.setURL("http://$clashController/connections")
                request.setHeader("Authorization", "Bearer $clashSecret")
                val list = JSONObject(request.execute().getContent().value).getJSONArray("connections")
                traffic.finish(buildMap {
                    for (i in 0 until list.length()) {
                        val item = list.getJSONObject(i)
                        put(item.getString("id"), Bytes(item.getLong("upload"), item.getLong("download")))
                    }
                })
            } finally {
                http.close()
            }
        } catch (e: Exception) {
            Log.w("Kite", "重载前读取连接尾量失败，降级使用已结算累计流量", e)
            traffic.currentTotal
        }
    }

    fun close() {
        closed = true
        callbacks.detach()
        stopSampling()
        if (receiverRegistered) {
            runCatching { service.unregisterReceiver(powerEvents) }
            receiverRegistered = false
        }
        client.disconnect()
    }

    fun onDnsRequest() = recovery.onDns(SystemClock.elapsedRealtime())

    override fun writeConnectionEvents(events: ConnectionEvents) {
        val iterator = events.iterator()
        val snapshot = events.reset
        var checkStall = false
        while (iterator.hasNext()) {
            val event = iterator.next()
            val id = event.getID()
            when (event.type.toLong()) {
                Libbox.ConnectionEventUpdate -> traffic.update(id, Bytes(event.uplinkDelta, event.downlinkDelta))
                Libbox.ConnectionEventNew, Libbox.ConnectionEventClosed -> {
                    val item = event.connection
                    if (item == null) {
                        traffic.forget(id)
                        continue
                    }
                    val ended = event.type.toLong() == Libbox.ConnectionEventClosed || item.closedAt != 0L
                    val inbound = item.inbound
                    traffic.record(id, inbound, item.outboundType, Bytes(item.uplinkTotal, item.downlinkTotal), ended)
                    if (!ended && !snapshot && inbound == "tun-in" && (item.network == "tcp" || item.protocol == "quic")) {
                        recovery.onConnect(item.outbound, SystemClock.elapsedRealtime())
                        checkStall = true
                    }
                }
            }
        }
        if (checkStall) scheduleFirstStallCheck()
    }

    override fun writeGroups(message: OutboundGroupIterator) {
        var proxySelected: String? = null
        var auto: OutboundGroup? = null
        while (message.hasNext()) {
            val group = message.next()
            when (group.tag) {
                "proxy" -> proxySelected = group.selected
                "auto" -> auto = group
            }
        }
        val tag = proxySelected ?: return
        val autoGroup = auto ?: return
        val autoId = autoGroup.selected.ifEmpty { null }
        val available = autoGroup.hasSuccessfulTest()
        val name = if (tag == "auto") {
            val selectedName = names[autoId]
            if (selectedName != null) "自动 · $selectedName" else "自动"
        } else {
            names[tag] ?: return
        }
        kernelThread.execute {
            if (closed) return@execute
            autoNode = if (tag == "auto") autoId else null
            syncRecovery()
            recovery.onGroupResult(available)
            VpnState.postGroup(name, autoId)
            title = name
            if (ticker != null) notification.render(title, speed)
        }
    }

    // URLTest 未测通的节点没有历史时间。毫秒延迟可能恰好为 0，不能用它判断。
    private fun OutboundGroup.hasSuccessfulTest(): Boolean {
        val items = getItems()
        while (items.hasNext()) if (items.next().getURLTestTime() > 0) return true
        return false
    }

    override fun updateClashMode(newMode: String) = kernelThread.execute {
        if (closed) return@execute
        directMode = newMode == "Direct"
        syncRecovery()
    }
}
