package com.yafaya.kite

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import com.yafaya.kite.apps.AppsChannel
import com.yafaya.kite.system.BackupChannel
import com.yafaya.kite.system.SystemChannel
import com.yafaya.kite.vpn.VpnChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    companion object {
        // 磁贴和通知与桌面图标共用入口，避免在授权框或文件选择器上方再启动一个实例。
        fun launchIntent(context: Context): Intent =
            Intent.makeMainActivity(ComponentName(context, MainActivity::class.java))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(VpnChannel())
        flutterEngine.plugins.add(AppsChannel())
        flutterEngine.plugins.add(SystemChannel())
        flutterEngine.plugins.add(BackupChannel())
    }
}
