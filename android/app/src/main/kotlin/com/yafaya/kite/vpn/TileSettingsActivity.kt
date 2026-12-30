// 长按快捷设置磁贴时由系统打开, 转到 Kite 主页面后立即结束.
package com.yafaya.kite.vpn

import android.app.Activity
import android.os.Bundle
import com.yafaya.kite.MainActivity

// 系统长按时带着 CLEAR_TOP 启动. 直接指向 MainActivity 会关掉它上面的授权框或文件选择器, 所以在这里中转.
class TileSettingsActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(MainActivity.launchIntent(this))
        finish()
    }
}
