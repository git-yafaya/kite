// 快捷设置磁贴: 显示 VPN 状态和当前节点, 点按启停. 用保存下来的配置启动, 不需要打开界面.
package com.yafaya.kite.vpn

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.net.VpnService
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.yafaya.kite.MainActivity

class VpnTileService : TileService() {
    private val listener = object : VpnListener {
        override fun onStatus(status: VpnStatus) = render(status)
        override fun onNode() = render(VpnState.status)
    }

    override fun onStartListening() {
        render(VpnState.status)
        VpnState.addListener(listener)
    }

    override fun onStopListening() = VpnState.removeListener(listener)

    override fun onClick() {
        when (VpnState.status) {
            VpnStatus.started -> KiteVpnService.stop(this)
            VpnStatus.stopped ->
                // 没有节点, 或者还没授权 VPN 时, 要到界面里处理
                if (KiteVpnService.hasSavedConfig(this) && VpnService.prepare(this) == null) {
                    KiteVpnService.startSaved(this)
                } else {
                    openApp()
                }
            VpnStatus.starting, VpnStatus.stopping -> Unit
        }
    }

    private fun render(status: VpnStatus) {
        val tile = qsTile ?: return
        tile.state = when (status) {
            VpnStatus.starting, VpnStatus.started -> Tile.STATE_ACTIVE
            VpnStatus.stopping, VpnStatus.stopped -> Tile.STATE_INACTIVE
        }
        // 为 null 时系统显示自带的 "开启" 或 "关闭"
        tile.subtitle = when (status) {
            VpnStatus.starting -> "正在连接"
            VpnStatus.stopping -> "正在断开"
            VpnStatus.stopped -> VpnState.lastError?.let { "连接失败" }
            VpnStatus.started -> VpnState.node
        }
        tile.updateTile()
    }

    // Android 14 起只接受 PendingIntent, 更早的版本只有 Intent 这种写法
    @SuppressLint("StartActivityAndCollapseDeprecated")
    @Suppress("DEPRECATION")
    private fun openApp() {
        val intent = MainActivity.launchIntent(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 0, intent, PendingIntent.FLAG_IMMUTABLE))
        } else {
            startActivityAndCollapse(intent)
        }
    }
}
