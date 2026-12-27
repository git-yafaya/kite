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

    /** 磁贴和开机连接可能早于 Flutter 启动，旧配置也要带有离线名单和更新地址。 */
    fun upgrade(readOldNodes: () -> String) {
        if (!exists) return
        val json = JSONObject(config)
        val route = json.getJSONObject("route")
        val sets = route.getJSONArray("rule_set")
        if (sets.getJSONObject(0).has("initial_path")) return
        for (i in 0 until sets.length()) {
            val set = sets.getJSONObject(i)
            val tag = set.getString("tag")
            val source = when (tag) {
                "geosite-cn", "geosite-category-ads-all" -> "sing-geosite"
                "geoip-cn" -> "sing-geoip"
                else -> continue
            }
            set.remove("path")
            set.put("type", "remote")
                .put("initial_path", "$RULE_SETS/$tag.srs")
                .put("url", "https://raw.githubusercontent.com/SagerNet/$source/rule-set/$tag.srs")
                .put("http_client", JSONObject().put("detour", "proxy"))
                .put("update_interval", "1d")
        }
        if (namesFile.exists()) {
            configFile.writeText(json.toString())
            return
        }
        // 0.1.0 还没有节点名称文件，配置里有旧的 HTTP 客户端和空 direct 引用。
        route.remove("default_http_client")
        json.remove("http_clients")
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

// 磁贴和开机可能直接读到旧版留下的错误主机名。未选中的节点也会被自动组测速。
internal fun parseLaunchConfig(config: String): JSONObject {
    val json = JSONObject(config)
    val outbounds = json.getJSONArray("outbounds")
    for (i in 0 until outbounds.length()) {
        val outbound = outbounds.getJSONObject(i)
        when (outbound.getString("type")) {
            "hysteria2", "vless" -> require('@' !in outbound.optString("server")) {
                "服务器地址不能包含 @，请检查节点链接"
            }
        }
    }
    return json
}

// 两个迁移入口都在主线程。进程内新保存的配置由 Flutter 按当前格式生成，无需重复迁移。
private var checkedSavedConfig = false

internal fun Context.upgradeSavedConfig() {
    if (checkedSavedConfig) return
    SavedConfig(filesDir).upgrade {
        getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getString("flutter.nodes", "[]")!!
    }
    checkedSavedConfig = true
}
