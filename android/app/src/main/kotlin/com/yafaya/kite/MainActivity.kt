package com.yafaya.kite

import com.yafaya.kite.apps.AppsChannel
import com.yafaya.kite.system.BackupChannel
import com.yafaya.kite.system.SystemChannel
import com.yafaya.kite.vpn.VpnChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.plugins.add(VpnChannel())
        flutterEngine.plugins.add(AppsChannel())
        flutterEngine.plugins.add(SystemChannel())
        flutterEngine.plugins.add(BackupChannel())
    }
}
