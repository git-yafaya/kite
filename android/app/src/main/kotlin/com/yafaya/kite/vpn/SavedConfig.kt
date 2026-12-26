// 磁贴与开机启动共用的本机配置，和 Flutter 的写入在同一主线程执行。
package com.yafaya.kite.vpn

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.io.File

internal class SavedConfig(directory: File) {
    private val configFile = File(directory, "kite-config.json")
    private val namesFile = File(directory, "kite-node-names.json")

    val exists get() = configFile.exists()
    val config get() = configFile.readText()
    val nodeNames: Map<String, String> get() {
        val names = JSONObject(namesFile.readText())
        return names.keys().asSequence().associateWith(names::getString)
    }

    fun save(config: String, names: String) {
        configFile.writeText(config)
        namesFile.writeText(names)
    }

    fun clear() {
        configFile.delete()
        namesFile.delete()
    }

    /** 0.1.0 只保存过内核配置。保留原来的节点、选择、模式和自定义规则。 */
    fun upgrade(readOldNodes: () -> String) {
        if (!exists || namesFile.exists()) return
        val json = JSONObject(config)
        val route = json.getJSONObject("route")
        val sets = route.getJSONArray("rule_set")
        for (i in 0 until sets.length()) {
            val set = sets.getJSONObject(i)
            val tag = set.getString("tag")
            if (tag != "geosite-cn" && tag != "geoip-cn") continue
            set.put("type", "local").put("path", "$RULE_SETS/$tag.srs").remove("url")
        }
        route.remove("default_http_client")
        json.remove("http_clients")
        // 旧版磁贴直接读取已生成的配置，也要去掉指向空 direct 的拨号引用。
        val outbounds = json.getJSONArray("outbounds")
        for (i in 0 until outbounds.length()) {
            val outbound = outbounds.getJSONObject(i)
            if (outbound.optString("detour") == "direct") outbound.remove("detour")
        }
        val nodes = JSONArray(readOldNodes())
        val names = JSONObject()
        for (i in 0 until nodes.length()) {
            val node = nodes.getJSONObject(i)
            names.put(node.getString("id"), node.getString("name"))
        }
        save(json.toString(), names.toString())
    }
}

/** 仅升级旧数据时读取 shared_preferences 的旧版 Android 存储。 */
internal fun Context.upgradeSavedConfig() {
    SavedConfig(filesDir).upgrade {
        getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.nodes", "[]")!!
    }
}
