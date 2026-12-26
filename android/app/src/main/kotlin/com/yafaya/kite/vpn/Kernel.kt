// VPN 内核和测试内核共用的部分: 执行线程, libbox 初始化, 控制请求的默认实现.
package com.yafaya.kite.vpn

import android.content.Context
import android.util.Log
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.SystemProxyStatus
import java.util.concurrent.Executors

/** 所有内核的启停都在这一个线程里排队执行: 两种内核用同样的端口, 不能同时运行. */
val kernelThread = Executors.newSingleThreadExecutor()!!

private var libboxReady = false

/** 只在 [kernelThread] 里调用. */
fun setupLibbox(context: Context) {
    if (libboxReady) return
    Libbox.setup(SetupOptions().apply {
        basePath = context.filesDir.path
        workingPath = context.filesDir.path
        tempPath = context.cacheDir.path
        // Android 9 及以上需要, 见 golang/go#68760
        fixAndroidStack = true
        logMaxLines = 3000
    })
    libboxReady = true
}

/** 内核发来的控制请求, 除 serviceStop 外都用不到. */
interface HandlerDefaults : CommandServerHandler {
    override fun serviceReload(): Unit = unsupported("reload")

    override fun getSystemProxyStatus() = SystemProxyStatus()

    override fun setSystemProxyEnabled(enabled: Boolean) {}

    override fun connectSSHAgent(): Int = unsupported("ssh agent")

    override fun triggerNativeCrash(): Unit = unsupported("native crash")

    override fun writeDebugMessage(message: String) {
        Log.d("Kite", message)
    }
}

internal fun unsupported(feature: String): Nothing = throw UnsupportedOperationException("kite: $feature is not supported")
