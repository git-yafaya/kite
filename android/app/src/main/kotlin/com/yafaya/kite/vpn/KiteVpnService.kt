// VPN 服务: 前台通知, 用 libbox 启停 sing-box 内核, 按内核给的参数建立 tun.
package com.yafaya.kite.vpn

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.ParcelFileDescriptor
import android.util.Log
import com.yafaya.kite.MainActivity
import com.yafaya.kite.R
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.RoutePrefixIterator
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.SystemProxyStatus
import io.nekohasekai.libbox.TunOptions
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors

class KiteVpnService : VpnService(), PlatformDefaults, CommandServerHandler {
    companion object {
        private const val ACTION_START = "com.yafaya.kite.START"
        private const val ACTION_STOP = "com.yafaya.kite.STOP"
        private const val NOTIFICATION_CHANNEL = "vpn"
        private const val NOTIFICATION_ID = 1

        private var libboxReady = false

        private fun configFile(context: Context) = File(context.filesDir, "kite-config.json")

        fun hasSavedConfig(context: Context) = configFile(context).exists()

        /** 保存下次启动用的配置, null 表示清除. */
        fun saveConfig(context: Context, config: String?) {
            val file = configFile(context)
            if (config == null) file.delete() else file.writeText(config)
        }

        fun start(context: Context, config: String) {
            saveConfig(context, config)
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
    override val networkMonitor by lazy { DefaultNetworkMonitor(this) }

    // 启停都在这一个线程里排队执行, 不会交错.
    private val worker = Executors.newSingleThreadExecutor()
    private var commandServer: CommandServer? = null
    // 内核会 dup 一份 fd 自己用, 原件要由这里关, 系统才会拆掉 VPN; openTun 在内核的线程里调用
    @Volatile private var tun: ParcelFileDescriptor? = null

    override fun onStartCommand(intent: Intent, flags: Int, startId: Int): Int {
        when (intent.action) {
            // 保存配置也在主线程, 在这里读不会读到写了一半的文件
            ACTION_START -> startKernel(configFile(this).readText())
            ACTION_STOP -> stopKernel()
        }
        return START_NOT_STICKY
    }

    override fun onRevoke() = stopKernel()

    override fun onDestroy() {
        worker.shutdown()
    }

    private fun startKernel(config: String) {
        VpnState.post(VpnStatus.starting)
        startForeground(NOTIFICATION_ID, buildNotification())
        worker.execute {
            // 运行中再次启动 = 用新配置重载, 沿用现有的 CommandServer
            var server = commandServer
            try {
                if (server == null) {
                    setupLibbox()
                    server = Libbox.newCommandServer(this, this)
                    server.start()
                }
                server.startOrReloadService(config, OverrideOptions())
                commandServer = server
                applySelection(config)
                VpnState.post(VpnStatus.started)
            } catch (e: Exception) {
                Log.e("Kite", "start kernel", e)
                // 内核服务没起来 (重载失败时旧实例也已关闭), 只关掉 CommandServer, 不调 closeService
                server?.close()
                commandServer = null
                closeTun()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                // 先停服务再通知, 否则用户紧接着点连接时, 新的启动会被这里的 stopSelf 停掉
                VpnState.post(VpnStatus.stopped, e.message ?: e.toString())
            }
        }
    }

    /** 内核会优先恢复它缓存的节点和模式, 忽略配置里的默认值, 所以启动后按配置重新选一次. */
    private fun applySelection(config: String) {
        val json = JSONObject(config)
        val selector = json.getJSONArray("outbounds").getJSONObject(0)
        val mode = json.getJSONObject("experimental").getJSONObject("clash_api").getString("default_mode")
        val client = Libbox.newStandaloneCommandClient()
        client.setClashMode(mode)
        client.selectOutbound(selector.getString("tag"), selector.getString("default"))
    }

    private fun stopKernel() {
        VpnState.post(VpnStatus.stopping)
        worker.execute {
            commandServer?.let {
                it.closeService()
                it.close()
            }
            commandServer = null
            closeTun()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            VpnState.post(VpnStatus.stopped)
        }
    }

    private fun closeTun() {
        tun?.close()
        tun = null
    }

    private fun setupLibbox() {
        if (libboxReady) return
        Libbox.setup(SetupOptions().apply {
            basePath = filesDir.path
            workingPath = filesDir.path
            tempPath = cacheDir.path
            // Android 9 及以上需要, 见 golang/go#68760
            fixAndroidStack = true
            logMaxLines = 3000
        })
        libboxReady = true
    }

    private fun buildNotification(): Notification {
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(NotificationChannel(NOTIFICATION_CHANNEL, "VPN", NotificationManager.IMPORTANCE_LOW))
        val open = PendingIntent.getActivity(this, 0, Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        return Notification.Builder(this, NOTIFICATION_CHANNEL)
            .setSmallIcon(R.drawable.ic_tile)
            .setContentTitle("Kite")
            .setContentText("VPN 已开启")
            .setContentIntent(open)
            .setOngoing(true)
            .build()
    }

    // ---- PlatformInterface 中与 VPN 相关的部分 ----

    override fun autoDetectInterfaceControl(fd: Int) {
        check(protect(fd)) { "protect socket $fd failed" }
    }

    override fun openTun(options: TunOptions): Int {
        val builder = Builder()
            .setSession("Kite")
            .setMtu(options.mtu)
            .setMetered(false)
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
        // 重载时内核会再次 openTun, 新接口建好后再关旧的, VPN 不会中断
        tun?.close()
        tun = pfd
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

    override fun serviceReload() = throw UnsupportedOperationException("kite: reload is not supported")

    override fun getSystemProxyStatus() = SystemProxyStatus()

    override fun setSystemProxyEnabled(enabled: Boolean) {}

    override fun connectSSHAgent(): Int = throw UnsupportedOperationException("kite: ssh agent is not supported")

    override fun triggerNativeCrash() = throw UnsupportedOperationException("kite: native crash is not supported")

    override fun writeDebugMessage(message: String) {
        Log.d("Kite", message)
    }
}

private inline fun RoutePrefixIterator.forEach(action: (io.nekohasekai.libbox.RoutePrefix) -> Unit) {
    while (hasNext()) action(next())
}

private inline fun StringIterator.forEach(action: (String) -> Unit) {
    while (hasNext()) action(next())
}
