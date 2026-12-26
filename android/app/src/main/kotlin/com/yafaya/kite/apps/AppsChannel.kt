// 平台通道的 Kotlin 侧: kite/apps 读取已安装的应用和图标. 约定见 lib/core/installed_apps.dart.
package com.yafaya.kite.apps

import android.Manifest
import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.text.Collator

class AppsChannel : FlutterPlugin, MethodChannel.MethodCallHandler {
    private companion object {
        const val ICON_SIZE = 108
    }

    private lateinit var context: Context
    private lateinit var channel: MethodChannel

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        context = engine.applicationContext
        // 读应用列表和画图标较慢, 放到后台线程, 不卡界面
        val queue = engine.binaryMessenger.makeBackgroundTaskQueue()
        channel = MethodChannel(engine.binaryMessenger, "kite/apps", StandardMethodCodec.INSTANCE, queue)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) = channel.setMethodCallHandler(null)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) = when (call.method) {
        "list" -> result.success(list())
        "icon" -> result.success(icon(call.arguments as String))
        else -> result.notImplemented()
    }

    /** 能联网的应用, 按名称排序, 不含 Kite 自己. */
    private fun list(): List<Map<String, Any>> {
        val packages = context.packageManager
        val collator = Collator.getInstance()
        return packages.getInstalledPackages(PackageManager.GET_PERMISSIONS)
            .filter { it.packageName != context.packageName && it.requestedPermissions?.contains(Manifest.permission.INTERNET) == true }
            .map {
                val app = it.applicationInfo!!
                mapOf(
                    "package" to it.packageName,
                    "label" to app.loadLabel(packages).toString(),
                    "system" to (app.flags and ApplicationInfo.FLAG_SYSTEM != 0),
                )
            }
            .sortedWith { a, b -> collator.compare(a["label"], b["label"]) }
    }

    private fun icon(packageName: String): ByteArray {
        val bitmap = Bitmap.createBitmap(ICON_SIZE, ICON_SIZE, Bitmap.Config.ARGB_8888)
        context.packageManager.getApplicationIcon(packageName).apply {
            setBounds(0, 0, ICON_SIZE, ICON_SIZE)
            draw(Canvas(bitmap))
        }
        return ByteArrayOutputStream().also { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
    }
}
