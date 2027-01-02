// 平台通道的 Kotlin 侧: kite/vpn 启停 VPN 和测试内核, 保存配置和查询版本, kite/vpn/status 推送状态. 约定见 lib/core/vpn_channel.dart.
package com.yafaya.kite.vpn

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import io.nekohasekai.libbox.Libbox

class VpnChannel : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler, EventChannel.StreamHandler,
    PluginRegistry.ActivityResultListener, ActivityPluginBinding.OnSaveInstanceStateListener {
    private companion object {
        const val REQUEST_VPN_PERMISSION = 0x4b49
        const val REQUEST_NOTIFICATION_PERMISSION = 0x4b4a
        const val WAITING_FOR_PERMISSION = "kite.vpn.waitingForPermission"
    }

    private lateinit var appContext: Context
    private lateinit var mainHandler: Handler
    private lateinit var methodChannel: MethodChannel
    private lateinit var statusChannel: EventChannel
    private lateinit var flowChannel: EventChannel
    private val flows = FlowChannel()
    private val launchListeners = mutableListOf<VpnListener>()
    private var binding: ActivityPluginBinding? = null
    private var listener: VpnListener? = null
    @Volatile private var attached = false

    // 等待用户授权时暂存的启动请求
    private var pendingStart: Pair<MethodCall, MethodChannel.Result>? = null
    private var waitingForPermission = false

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        appContext = engine.applicationContext
        mainHandler = Handler(Looper.getMainLooper())
        attached = true
        methodChannel = MethodChannel(engine.binaryMessenger, "kite/vpn").apply { setMethodCallHandler(this@VpnChannel) }
        statusChannel = EventChannel(engine.binaryMessenger, "kite/vpn/status").apply { setStreamHandler(this@VpnChannel) }
        flowChannel = EventChannel(engine.binaryMessenger, "kite/vpn/flows").apply { setStreamHandler(flows) }
    }

    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        pendingStart = null
        stopListening()
        launchListeners.toList().forEach(VpnState::removeListener)
        launchListeners.clear()
        flows.onCancel(null)
        flowChannel.setStreamHandler(null)
        methodChannel.setMethodCallHandler(null)
        statusChannel.setStreamHandler(null)
        // 界面没了, 不会再有人来关
        kernelThread.execute(TestKernel::stop)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = if (::appContext.isInitialized) appContext else binding?.activity?.applicationContext
        if (context == null) return result.error("NO_CONTEXT", "插件尚未就绪", null)
        when (call.method) {
            "start" -> {
                val activity = binding?.activity
                val permission = VpnService.prepare(activity ?: context)
                if (permission == null) {
                    launch(context, activity, call, result)
                } else if (activity == null) {
                    result.error("NO_ACTIVITY", "界面未就绪，无法弹出 VPN 授权框", null)
                } else {
                    pendingStart = call to result
                    // 进程重建后，自动连接复用任务中原有的系统确认框。
                    if (!waitingForPermission) {
                        waitingForPermission = true
                        activity.startActivityForResult(permission, REQUEST_VPN_PERMISSION)
                    }
                }
            }
            "saveConfig" -> {
                SavedConfig(context.filesDir).save(call.argument("config")!!, call.argument("nodeNames")!!)
                result.success(null)
            }
            "clearConfig" -> {
                SavedConfig(context.filesDir).clear()
                result.success(null)
            }
            "stop" -> {
                KiteVpnService.stop(context)
                result.success(null)
            }
            "checkConfig" -> {
                val config = call.arguments as String
                kernelThread.execute {
                    // 只构造配置，不启动服务或触发名单更新。回调一律切回主线程回复 Flutter。
                    try {
                        setupLibbox(context)
                    } catch (e: Exception) {
                        mainHandler.post { if (attached) result.error("SETUP_FAILED", e.message, null) }
                        return@execute
                    }
                    try {
                        Libbox.checkConfig(config)
                        mainHandler.post { if (attached) result.success(null) }
                    } catch (e: Exception) {
                        mainHandler.post { if (attached) result.error("INVALID_CONFIG", e.message, null) }
                    }
                }
            }
            "startTest" -> {
                val config = call.arguments as String
                kernelThread.execute {
                    val error = runCatching { TestKernel.start(context, config) }.exceptionOrNull()
                    mainHandler.post {
                        if (!attached) return@post
                        if (error == null) result.success(null) else result.error("TEST_FAILED", error.message, null)
                    }
                }
            }
            "stopTest" -> {
                kernelThread.execute(TestKernel::stop)
                result.success(null)
            }
            "versions" -> result.success(
                mapOf(
                    "app" to context.packageManager.getPackageInfo(context.packageName, 0).versionName,
                    "core" to Libbox.version(),
                ),
            )
            else -> result.notImplemented()
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_VPN_PERMISSION) return false
        waitingForPermission = false
        // 系统可能把结果交给新进程。旧的 Dart 请求已丢失时，不启动旧配置。
        val (call, result) = pendingStart ?: return true
        pendingStart = null
        val activity = binding?.activity
        val context = if (::appContext.isInitialized) appContext else activity?.applicationContext
        if (resultCode == Activity.RESULT_OK && context != null) {
            launch(context, activity, call, result)
        } else if (resultCode == Activity.RESULT_OK) {
            result.error("NO_ACTIVITY", "界面已销毁，请重试", null)
        } else {
            result.error("VPN_DENIED", "VPN permission denied by user", null)
        }
        return true
    }

    /** 启动服务, 等状态变成 started 或 stopped 后再回复 Dart. */
    private fun launch(context: Context, activity: Activity?, call: MethodCall, result: MethodChannel.Result) {
        // 重载时不问, 免得拒绝过的人改一次设置就被问一次. 不等回答, 拒绝了也照常连接
        if (VpnState.status == VpnStatus.stopped && activity != null) askForNotifications(activity)
        val launchListener = object : VpnListener {
            override fun onStatus(status: VpnStatus) {
                when (status) {
                    VpnStatus.started -> if (attached) result.success(null)
                    VpnStatus.stopped -> {
                        val error = VpnState.lastError
                        // 用户在重载中主动断开，当前请求到此为止。
                        if (attached) {
                            if (error == null) result.success(null) else result.error("START_FAILED", error, null)
                        }
                    }
                    else -> return
                }
                launchListeners -= this
                VpnState.removeListener(this)
            }
        }
        launchListeners += launchListener
        VpnState.addListener(launchListener)
        KiteVpnService.start(context, call.argument("config")!!, call.argument("nodeNames")!!)
    }

    /** 被拒绝两次后系统不会再弹. */
    private fun askForNotifications(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATION_PERMISSION)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        stopListening()
        val sender = object : VpnListener {
            override fun onStatus(status: VpnStatus) = events.success(status.name)
            override fun onAuto(id: String?) = events.success(mapOf("auto" to id))
            override fun onTraffic(sample: TrafficSample) = events.success(mapOf(
                "up" to sample.speed.up, "down" to sample.speed.down,
                "totalUp" to sample.total.up, "totalDown" to sample.total.down,
            ))
        }
        // 重开界面时先补上当前值
        sender.onStatus(VpnState.status)
        VpnState.autoId?.let(sender::onAuto)
        VpnState.traffic?.let(sender::onTraffic)
        listener = sender
        VpnState.addListener(sender)
    }

    override fun onCancel(arguments: Any?) = stopListening()

    private fun stopListening() {
        listener?.let(VpnState::removeListener)
        listener = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
        binding.addOnSaveStateListener(this)
    }

    override fun onDetachedFromActivity() {
        binding?.removeActivityResultListener(this)
        binding?.removeOnSaveStateListener(this)
        binding = null
    }

    override fun onSaveInstanceState(bundle: Bundle) {
        bundle.putBoolean(WAITING_FOR_PERMISSION, waitingForPermission)
    }

    override fun onRestoreInstanceState(bundle: Bundle?) {
        waitingForPermission = bundle?.getBoolean(WAITING_FOR_PERMISSION) == true
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
}
