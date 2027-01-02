// 平台通道的 Kotlin 侧: kite/system 负责开机自动连接, 从最近任务隐藏, 添加控制中心开关, 安装新版本. 约定见 lib/core/system_channel.dart.
package com.yafaya.kite.system

import android.app.ActivityManager
import android.app.StatusBarManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.drawable.Icon
import android.os.Build
import androidx.core.content.FileProvider
import com.yafaya.kite.R
import com.yafaya.kite.vpn.BootReceiver
import com.yafaya.kite.vpn.VpnTileService
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class SystemChannel : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        context = engine.applicationContext
        // 开机开关要等系统写入磁盘，使用串行后台队列，避免阻塞界面。
        val queue = engine.binaryMessenger.makeBackgroundTaskQueue()
        channel = MethodChannel(engine.binaryMessenger, "kite/system", StandardMethodCodec.INSTANCE, queue)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) = channel.setMethodCallHandler(null)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "setConnectOnBoot" -> {
                setConnectOnBoot(call.arguments as Boolean)
                result.success(null)
            }
            "setHiddenFromRecents" -> {
                context.getSystemService(ActivityManager::class.java).appTasks.forEach { it.setExcludeFromRecents(call.arguments as Boolean) }
                result.success(null)
            }
            "addTile" -> addTile(result)
            "installApk" -> {
                try {
                    installApk(File(call.arguments as String))
                    result.success(null)
                } catch (e: Exception) {
                    result.error("INSTALL_FAILED", e.message, null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun setConnectOnBoot(enabled: Boolean) {
        val component = ComponentName(context, BootReceiver::class.java)
        val manager = context.packageManager
        // 清单中默认停用，首次打开不用覆写系统的默认状态。
        val active = manager.getComponentEnabledSetting(component) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        if (active == enabled) return
        val state = if (enabled) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DISABLED
        manager.setComponentEnabledSetting(component, state, PackageManager.DONT_KILL_APP or PackageManager.SYNCHRONOUS)
    }

    private fun installApk(apk: File) {
        val uri = FileProvider.getUriForFile(context, "${context.packageName}.update", apk)
        context.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_GRANT_READ_URI_PERMISSION),
        )
    }

    /** 弹出系统的确认框. Android 12 没有这个功能, 和其他失败一样回复 unsupported. */
    private fun addTile(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return result.success("unsupported")
        val statusBar = context.getSystemService(StatusBarManager::class.java) ?: return result.success("unsupported")
        try {
            statusBar.requestAddTileService(
                ComponentName(context, VpnTileService::class.java),
                "Kite",
                Icon.createWithResource(context, R.drawable.ic_tile),
                context.mainExecutor,
            ) { code ->
                result.success(
                    when (code) {
                        StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ADDED -> "added"
                        StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED -> "exists"
                        StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_NOT_ADDED -> "declined"
                        else -> "unsupported"
                    },
                )
            }
        } catch (_: Exception) {
            result.success("unsupported")
        }
    }
}
