// VPN 内核和测试内核共用的部分: 执行线程, libbox 初始化, 控制请求的默认实现.
package com.yafaya.kite.vpn

import android.content.Context
import android.util.Log
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.SystemProxyStatus
import java.io.File
import java.util.concurrent.Executors

/** 所有内核的启停都在这一个线程里排队执行: 两种内核用同样的端口, 不能同时运行. */
val kernelThread = Executors.newSingleThreadScheduledExecutor()!!

/** 分流名单: 安装包 assets 和内核工作目录里用同样的路径. */
internal const val RULE_SETS = "rule-sets"

private var libboxReady = false

/** 只在 [kernelThread] 里调用. */
fun setupLibbox(context: Context) {
    if (libboxReady) return
    copyRuleSets(context)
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

/** 内核只能读普通文件. 每次都覆盖, 升级 App 后用上新名单. */
private fun copyRuleSets(context: Context) {
    val directory = File(context.filesDir, RULE_SETS).apply { mkdirs() }
    for (name in context.assets.list(RULE_SETS)!!) {
        context.assets.open("$RULE_SETS/$name").use { input ->
            File(directory, name).outputStream().use(input::copyTo)
        }
    }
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
