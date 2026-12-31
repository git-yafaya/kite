// 磁贴与开机启动共用的本机配置，和 Flutter 的写入在同一主线程执行。
package com.yafaya.kite.vpn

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
}
