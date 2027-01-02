// VPN 内核和测试内核共用的部分: 执行线程, libbox 初始化, 控制请求的默认实现.
package com.yafaya.kite.vpn

import android.content.Context
import android.util.Log
import io.nekohasekai.libbox.CommandServerHandler
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.SetupOptions
import io.nekohasekai.libbox.SystemProxyStatus
import java.io.File
import java.io.InputStream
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

/** 内核从普通文件读取随包名单。独立的下载缓存由内核管理。APK 未更新且名单文件齐全时跳过冷启动重复拷贝。 */
private fun copyRuleSets(context: Context) {
    val version = context.packageManager.getPackageInfo(context.packageName, 0).lastUpdateTime
    syncRuleSets(
        directory = File(context.filesDir, RULE_SETS),
        version = version,
        names = context.assets.list(RULE_SETS)!!,
        openAsset = { context.assets.open("$RULE_SETS/$it") },
    )
}

internal fun syncRuleSets(
    directory: File,
    version: Long,
    names: Array<String>,
    openAsset: (String) -> InputStream,
) {
    val stamp = File(directory, ".version")
    val expected = version.toString()
    if (stamp.isFile && stamp.readText() == expected && names.all { File(directory, it).let { f -> f.isFile && f.length() > 0L } }) {
        return
    }
    directory.mkdirs()
    // 先清旧戳记: 若拷贝中途进程被回收, 下次启动仍会重新写齐.
    stamp.delete()
    for (name in names) {
        openAsset(name).use { input ->
            File(directory, name).outputStream().use(input::copyTo)
        }
    }
    stamp.writeText(expected)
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
