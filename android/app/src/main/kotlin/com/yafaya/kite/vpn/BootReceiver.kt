// 开机后自动连接. 清单里默认停用, 在设置里打开后才启用.
package com.yafaya.kite.vpn

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.VpnService

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED) return
        // 没有节点或授权被收回时, 开机阶段没有界面可以处理, 等用户自己打开
        if (KiteVpnService.hasSavedConfig(context) && VpnService.prepare(context) == null) KiteVpnService.startSaved(context)
    }
}
