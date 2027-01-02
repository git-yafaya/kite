// 由系统选择备份文件。只在本次操作中使用授权，不申请整个存储空间的访问权限。
package com.yafaya.kite.system

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.widget.Toast
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import kotlin.concurrent.thread

internal const val MAX_BACKUP_BYTES = 8 * 1024 * 1024
internal class BackupTooLarge : IOException()

private const val REQUEST_SAVE = 0x4b42
private const val REQUEST_PICK = 0x4b43

/** 选文件期间进程被回收时，待写内容和 Dart 请求都已丢失，只能请用户重做。取消时不用提示。 */
internal fun interruptedMessage(requestCode: Int, resultCode: Int): String? = when {
    resultCode != Activity.RESULT_OK -> null
    requestCode == REQUEST_SAVE -> "导出未完成，请重新导出"
    else -> "恢复未完成，请重新选择备份"
}

/** 网盘返回的流不一定预先知道长度，读取时就限制总字节数。 */
internal fun readBackupBytes(input: InputStream): ByteArray {
    val bytes = ByteArrayOutputStream()
    val chunk = ByteArray(DEFAULT_BUFFER_SIZE)
    while (true) {
        val count = input.read(chunk)
        if (count < 0) return bytes.toByteArray()
        if (bytes.size() + count > MAX_BACKUP_BYTES) throw BackupTooLarge()
        bytes.write(chunk, 0, count)
    }
}

class BackupChannel : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler,
    PluginRegistry.ActivityResultListener {
    private class Pending(val result: MethodChannel.Result, val bytes: ByteArray?)

    private lateinit var channel: MethodChannel
    private lateinit var mainHandler: Handler
    private var binding: ActivityPluginBinding? = null
    private var pending: Pending? = null
    @Volatile private var attached = false

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        mainHandler = Handler(Looper.getMainLooper())
        attached = true
        channel = MethodChannel(engine.binaryMessenger, "kite/backup")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        channel.setMethodCallHandler(null)
        pending = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        binding.addActivityResultListener(this)
    }

    override fun onDetachedFromActivity() {
        binding?.removeActivityResultListener(this)
        binding = null
    }

    override fun onDetachedFromActivityForConfigChanges() = onDetachedFromActivity()
    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) return result.error("BACKUP_BUSY", "文件选择器已打开", null)
        val activity = binding?.activity ?: return result.error("NO_ACTIVITY", "界面未就绪", null)
        val intent = when (call.method) {
            "save" -> Intent(Intent.ACTION_CREATE_DOCUMENT).putExtra(Intent.EXTRA_TITLE, call.argument<String>("name"))
            "pick" -> Intent(Intent.ACTION_OPEN_DOCUMENT)
            else -> return result.notImplemented()
        }
        intent.addCategory(Intent.CATEGORY_OPENABLE)
        val bytes = if (call.method == "save") call.argument<ByteArray>("bytes")!! else null
        if (bytes != null && bytes.size > MAX_BACKUP_BYTES) {
            return result.error("BACKUP_SIZE", "备份超过 8 MiB，无法导出", null)
        }
        // 网盘可能把 JSON 标成普通文本或二进制文件，交给 Dart 校验实际内容。
        intent.type = if (bytes == null) "*/*" else "application/json"
        pending = Pending(result, bytes)
        try {
            activity.startActivityForResult(intent, if (bytes == null) REQUEST_PICK else REQUEST_SAVE)
        } catch (_: ActivityNotFoundException) {
            pending = null
            result.error("NO_PICKER", "系统没有可用的文件选择器", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_SAVE && requestCode != REQUEST_PICK) return false
        val task = pending
        if (task == null) {
            val activity = binding?.activity
            if (activity != null) {
                interruptedMessage(requestCode, resultCode)?.let { Toast.makeText(activity, it, Toast.LENGTH_LONG).show() }
            }
            return true
        }
        pending = null
        val bytes = task.bytes
        if (resultCode != Activity.RESULT_OK) {
            task.result.success(if (bytes == null) null else false)
            return true
        }
        val uri = data?.data
        if (uri == null) {
            task.result.error("NO_DOCUMENT", "系统未返回文件位置", null)
            return true
        }
        val activity = binding?.activity
        if (activity == null) {
            task.result.error("NO_ACTIVITY", "界面已销毁，请重试", null)
            return true
        }
        val resolver = activity.contentResolver
        thread(name = "kite-backup") {
            try {
                if (bytes == null) {
                    val input = resolver.openInputStream(uri) ?: throw IOException()
                    val payload = input.use(::readBackupBytes)
                    mainHandler.post { if (attached) task.result.success(payload) }
                } else {
                    val output = resolver.openOutputStream(uri, "wt") ?: throw IOException()
                    output.use { it.write(bytes) }
                    mainHandler.post { if (attached) task.result.success(true) }
                }
            } catch (_: BackupTooLarge) {
                mainHandler.post { if (attached) task.result.error("BACKUP_SIZE", "文件超过 8 MiB，请选择 Kite 导出的备份", null) }
            } catch (_: IOException) {
                mainHandler.post { if (attached) task.result.error("BACKUP_IO", if (bytes == null) "读取备份失败" else "写入备份失败", null) }
            } catch (_: SecurityException) {
                mainHandler.post { if (attached) task.result.error("BACKUP_ACCESS", "没有权限访问所选文件", null) }
            }
        }
        return true
    }
}
