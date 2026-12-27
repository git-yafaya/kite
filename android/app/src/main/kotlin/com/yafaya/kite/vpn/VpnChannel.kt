// 平台通道的 Kotlin 侧: kite/vpn 启停 VPN 和测试内核, 保存配置和查询版本, kite/vpn/status 推送状态. 约定见 lib/core/vpn_channel.dart.
package com.yafaya.kite.vpn

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.net.VpnService
import android.os.Build
import android.os.Bundle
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

    private lateinit var methodChannel: MethodChannel
    private lateinit var statusChannel: EventChannel
    private lateinit var flowChannel: EventChannel
    private val flows = FlowChannel()
    private var binding: ActivityPluginBinding? = null
    private var statusListener: ((VpnStatus) -> Unit)? = null
    private var autoListener: ((String?) -> Unit)? = null
    private var trafficListener: ((TrafficSample) -> Unit)? = null

    // 等待用户授权时暂存的启动请求
    private var pendingStart: Pair<MethodCall, MethodChannel.Result>? = null
    private var waitingForPermission = false

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        methodChannel = MethodChannel(engine.binaryMessenger, "kite/vpn").apply { setMethodCallHandler(this@VpnChannel) }
        statusChannel = EventChannel(engine.binaryMessenger, "kite/vpn/status").apply { setStreamHandler(this@VpnChannel) }
        flowChannel = EventChannel(engine.binaryMessenger, "kite/vpn/flows").apply { setStreamHandler(flows) }
    }

    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        stopListening()
        flows.onCancel(null)
        flowChannel.setStreamHandler(null)
        methodChannel.setMethodCallHandler(null)
        statusChannel.setStreamHandler(null)
        // 界面没了, 不会再有人来关
        kernelThread.execute(TestKernel::stop)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val activity = binding!!.activity
        when (call.method) {
            "start" -> {
                val permission = VpnService.prepare(activity)
                if (permission == null) {
                    launch(activity, call, result)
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
                SavedConfig(activity.filesDir).save(call.argument("config")!!, call.argument("nodeNames")!!)
                result.success(null)
            }
            "clearConfig" -> {
                SavedConfig(activity.filesDir).clear()
                result.success(null)
            }
            "stop" -> {
                KiteVpnService.stop(activity)
                result.success(null)
            }
            "checkConfig" -> {
                val config = call.arguments as String
                val context = activity.applicationContext
                kernelThread.execute {
                    // 只构造配置，不启动服务或触发名单更新。
                    try {
                        setupLibbox(context)
                    } catch (e: Exception) {
                        result.error("SETUP_FAILED", e.message, null)
                        return@execute
                    }
                    try {
                        Libbox.checkConfig(config)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("INVALID_CONFIG", e.message, null)
                    }
                }
            }
            "startTest" -> {
                val config = call.arguments as String
                kernelThread.execute {
                    val error = runCatching { TestKernel.start(activity.applicationContext, config) }.exceptionOrNull()
                    activity.runOnUiThread {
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
                    "app" to activity.packageManager.getPackageInfo(activity.packageName, 0).versionName,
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
        if (resultCode == Activity.RESULT_OK) {
            launch(binding!!.activity, call, result)
        } else {
            result.error("VPN_DENIED", "VPN permission denied by user", null)
        }
        return true
    }

    /** 启动服务, 等状态变成 started 或 stopped 后再回复 Dart. */
    private fun launch(activity: Activity, call: MethodCall, result: MethodChannel.Result) {
        // 重载时不问, 免得拒绝过的人改一次设置就被问一次. 不等回答, 拒绝了也照常连接
        if (VpnState.status == VpnStatus.stopped) askForNotifications(activity)
        VpnState.addListener(object : (VpnStatus) -> Unit {
            override fun invoke(status: VpnStatus) {
                when (status) {
                    VpnStatus.started -> result.success(null)
                    VpnStatus.stopped -> {
                        val error = VpnState.lastError
                        // 用户在重载中主动断开，当前请求到此为止。
                        if (error == null) result.success(null) else result.error("START_FAILED", error, null)
                    }
                    else -> return
                }
                VpnState.removeListener(this)
            }
        })
        KiteVpnService.start(activity, call.argument("config")!!, call.argument("nodeNames")!!)
    }

    /** 被拒绝两次后系统不会再弹. */
    private fun askForNotifications(activity: Activity) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) return
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQUEST_NOTIFICATION_PERMISSION)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        events.success(VpnState.status.name)
        val listener: (VpnStatus) -> Unit = { events.success(it.name) }
        statusListener = listener
        VpnState.addListener(listener)
        val auto: (String?) -> Unit = { events.success(mapOf("auto" to it)) }
        autoListener = auto
        VpnState.addAutoListener(auto)
        val traffic: (TrafficSample) -> Unit = { sample ->
            events.success(mapOf(
                "up" to sample.speed.up, "down" to sample.speed.down,
                "totalUp" to sample.total.up, "totalDown" to sample.total.down,
            ))
        }
        trafficListener = traffic
        VpnState.addTrafficListener(traffic)
    }

    override fun onCancel(arguments: Any?) = stopListening()

    private fun stopListening() {
        statusListener?.let(VpnState::removeListener)
        statusListener = null
        autoListener?.let(VpnState::removeAutoListener)
        autoListener = null
        trafficListener?.let(VpnState::removeTrafficListener)
        trafficListener = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        binding.activity.upgradeSavedConfig()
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
