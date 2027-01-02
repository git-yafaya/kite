// 未连接时测节点用的内核: 不建 tun, 不需要 VPN 授权, 不影响其他应用的流量. 测完由调用方关闭.
package com.yafaya.kite.vpn

import android.content.Context
import io.nekohasekai.libbox.CommandServer
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.OverrideOptions
import io.nekohasekai.libbox.TunOptions

/** 只在 [kernelThread] 里调用. */
object TestKernel {
    private var server: CommandServer? = null
    private var platform: TestPlatform? = null

    fun start(context: Context, config: String) {
        stop()
        setupLibbox(context)
        val platform = TestPlatform(context)
        val server = Libbox.newCommandServer(platform, platform)
        try {
            server.startOrReloadService(config, OverrideOptions())
        } catch (e: Exception) {
            server.close()
            platform.networkMonitor.stop()
            throw e
        }
        this.platform = platform
        this.server = server
    }

    /** 没在运行时什么都不做. */
    fun stop() {
        server?.let {
            it.closeService()
            it.close()
        }
        server = null
        platform?.networkMonitor?.stop()
        platform = null
    }
}

private class TestPlatform(override val context: Context) : PlatformDefaults, HandlerDefaults {
    override val networkMonitor = DefaultNetworkMonitor(context)

    // 自己没有开 VPN, 不用让 socket 绕开它
    override fun autoDetectInterfaceControl(fd: Int) {}

    override fun openTun(options: TunOptions): Int = unsupported("tun")

    override fun serviceStop(): Unit = unsupported("stop")
}
