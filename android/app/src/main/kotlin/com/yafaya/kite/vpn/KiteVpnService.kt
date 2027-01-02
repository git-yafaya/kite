// VPN 服务: 用 libbox 启停 sing-box 内核, 按内核给的参数建立 tun.
package com.yafaya.kite.vpn

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Network
import android.net.VpnService
import android.os.ParcelFileDescriptor
import android.util.Log
import io.nekohasekai.libbox.CommandClient
import io.nekohasekai.libbox.CommandClientOptions
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.RoutePrefixIterator
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.TunOptions
import org.json.JSONObject

class KiteVpnService : VpnService(), PlatformDefaults, HandlerDefaults {
    companion object {
        private const val ACTION_START = "com.yafaya.kite.START"
        private const val ACTION_STOP = "com.yafaya.kite.STOP"

        fun hasSavedConfig(context: Context) = SavedConfig(context.filesDir).exists

        fun start(context: Context, config: String, nodeNames: String) {
            SavedConfig(context.filesDir).save(config, nodeNames)
            startSaved(context)
        }

        fun startSaved(context: Context) {
            context.startForegroundService(Intent(context, KiteVpnService::class.java).setAction(ACTION_START))
        }

        fun stop(context: Context) {
            context.startService(Intent(context, KiteVpnService::class.java).setAction(ACTION_STOP))
        }
    }

    override val context: Context get() = this
    override val networkMonitor by lazy { DefaultNetworkMonitor(this, ::syncUnderlyingNetwork) }

    private val notification by lazy { VpnNotification(this, Intent(this, KiteVpnService::class.java).setAction(ACTION_STOP)) }
    private var commandServer: CommandServer? = null
    private var controlClient: CommandClient? = null
    @Volatile private var monitor: VpnMonitor? = null
    // 内核会 dup 一份 fd 自己用, 原件要由这里关, 系统才会拆掉 VPN; openTun 在内核的线程里调用
    @Volatile private var tun: ParcelFileDescriptor? = null
    private var underlyingSynced = false
    private var lastUnderlying: Network? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> startSavedKernel()
            ACTION_STOP -> stopKernel()
        }
        return START_NOT_STICKY
    }

    override fun onRevoke() = stopKernel()

    private fun startSavedKernel() {
        VpnState.post(VpnStatus.starting)
        notification.show()
        kernelThread.execute {
            // 运行中再次启动 = 用新配置重载, 沿用现有的 CommandServer
            var server = commandServer
            try {
                val saved = SavedConfig(filesDir)
                val config = saved.config
                val nodeNames = saved.nodeNames
                TestKernel.stop()
                val json = JSONObject(config)
                val clash = json.getJSONObject("experimental").getJSONObject("clash_api")
                val previous = monitor?.finish() ?: Bytes()
                monitor?.close()
                monitor = null
                if (server == null) {
                    setupLibbox(this)
                    server = Libbox.newCommandServer(this, this)
                    server.start()
                }
                server.startOrReloadService(config, OverrideOptions())
                commandServer = server
                applySelection(json)
                monitor = VpnMonitor(
                    service = this,
                    server = server,
                    notification = notification,
                    names = nodeNames,
                    previous = previous,
                    clashController = clash.getString("external_controller"),
                    clashSecret = clash.getString("secret"),
                ).also { it.start() }
                VpnState.post(VpnStatus.started)
            } catch (e: Exception) {
                Log.e("Kite", "start kernel", e)
                monitor?.close()
                monitor = null
                notification.close()
                // 配置应用和监测订阅也可能在内核已经启动后报错。
                controlClient?.disconnect()
                controlClient = null
                commandServer?.closeService()
                server?.close()
                commandServer = null
                networkMonitor.stop()
                closeTun()
                stopSelf()
                // 先停服务再通知, 否则用户紧接着点连接时, 新的启动会被这里的 stopSelf 停掉
                VpnState.post(VpnStatus.stopped, e.message ?: e.toString())
            }
        }
    }

    /** 内核会优先恢复它缓存的节点和模式, 忽略配置里的默认值, 所以启动后按配置重新选一次; 复用长连接客户端并在异常失联时重建重试一次. */
    private fun applySelection(json: JSONObject) {
        val selector = json.getJSONArray("outbounds").getJSONObject(0)
        val groupTag = selector.getString("tag")
        val selectedTag = selector.getString("default")
        val mode = json.getJSONObject("experimental").getJSONObject("clash_api").getString("default_mode")
        val existing = controlClient
        val client = existing ?: newControlClient().also { controlClient = it }
        try {
            client.setClashMode(mode)
            client.selectOutbound(groupTag, selectedTag)
        } catch (firstError: Exception) {
            if (existing == null) throw firstError
            runCatching { existing.disconnect() }
            val fresh = newControlClient().also { controlClient = it }
            fresh.setClashMode(mode)
            fresh.selectOutbound(groupTag, selectedTag)
        }
    }

    private fun newControlClient(): CommandClient =
        Libbox.newCommandClient(CommandEvents(null), CommandClientOptions())

    private fun stopKernel() {
        VpnState.post(VpnStatus.stopping)
        kernelThread.execute {
            monitor?.close()
            monitor = null
            notification.close()
            controlClient?.disconnect()
            controlClient = null
            commandServer?.let {
                it.closeService()
                it.close()
            }
            commandServer = null
            networkMonitor.stop()
            closeTun()
            stopSelf()
            VpnState.post(VpnStatus.stopped)
        }
    }

    @Synchronized
    private fun closeTun() {
        tun?.close()
        tun = null
        underlyingSynced = false
        lastUnderlying = null
    }

    @Synchronized
    private fun syncUnderlyingNetwork(network: Network?) {
        if (tun == null) return
        if (underlyingSynced && lastUnderlying == network) return
        lastUnderlying = network
        underlyingSynced = true
        setUnderlyingNetworks(underlyingNetworks(network))
    }

    private fun underlyingNetworks(network: Network?): Array<Network> =
        if (network != null) arrayOf(network) else emptyArray()

    // ---- PlatformInterface 中与 VPN 相关的部分 ----

    override fun findConnectionOwner(
        ipProtocol: Int, sourceAddress: String, sourcePort: Int, destinationAddress: String, destinationPort: Int,
    ): ConnectionOwner {
        // DNS 在路由层直接被接管，不会发出普通连接事件。只记请求时间，不收集域名或应用信息。
        if (destinationPort == 53) monitor?.onDnsRequest()
        return super<PlatformDefaults>.findConnectionOwner(ipProtocol, sourceAddress, sourcePort, destinationAddress, destinationPort)
    }

    override fun autoDetectInterfaceControl(fd: Int) {
        check(protect(fd)) { "protect socket $fd failed" }
    }

    override fun openTun(options: TunOptions): Int {
        val initialNetwork = networkMonitor.network
        val builder = Builder()
            .setSession("Kite")
            .setMtu(options.mtu)
            .setMetered(false)
            .setUnderlyingNetworks(underlyingNetworks(initialNetwork))
        options.inet4Address.forEach { builder.addAddress(it.address(), it.prefix()) }
        options.inet6Address.forEach { builder.addAddress(it.address(), it.prefix()) }
        if (options.autoRoute) {
            if (options.dnsMode.value != Libbox.DNSModeDisabled) {
                options.dnsServerAddress.forEach { builder.addDnsServer(it) }
            }
            // RouteRange 是内核算好的、已扣除排除网段的路由
            options.inet4RouteRange.forEach { builder.addRoute(it.address(), it.prefix()) }
            options.inet6RouteRange.forEach { builder.addRoute(it.address(), it.prefix()) }
            options.includePackage.forEach { ifInstalled(it, builder::addAllowedApplication) }
            options.excludePackage.forEach { ifInstalled(it, builder::addDisallowedApplication) }
        }
        val pfd = checkNotNull(builder.establish()) { "VPN permission missing or revoked" }
        synchronized(this) {
            // 重载时内核会再次 openTun, 新接口建好后再关旧的, VPN 不会中断
            tun?.close()
            tun = pfd
            lastUnderlying = initialNetwork
            underlyingSynced = true
            val latestNetwork = networkMonitor.network
            if (latestNetwork != initialNetwork) {
                lastUnderlying = latestNetwork
                setUnderlyingNetworks(underlyingNetworks(latestNetwork))
            }
        }
        return pfd.fd
    }

    /** 名单里的应用可能在选过之后被卸载, 系统文档说这时会抛异常 (安卓 16 实测直接忽略), 跳过它, 不让整个连接失败. */
    private fun ifInstalled(packageName: String, add: (String) -> Unit) {
        try {
            add(packageName)
        } catch (e: PackageManager.NameNotFoundException) {
            Log.w("Kite", "skip uninstalled app $packageName", e)
        }
    }

    // ---- CommandServerHandler: 内核发来的控制请求 ----

    override fun serviceStop() = stopKernel()
}

private inline fun RoutePrefixIterator.forEach(action: (io.nekohasekai.libbox.RoutePrefix) -> Unit) {
    while (hasNext()) action(next())
}

private inline fun StringIterator.forEach(action: (String) -> Unit) {
    while (hasNext()) action(next())
}
