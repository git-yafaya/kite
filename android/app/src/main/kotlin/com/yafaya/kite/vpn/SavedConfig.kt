// 磁贴与开机启动共用的本机配置；采用临时文件原子重命名，防止主线程写入与内核线程读取并发撞出半截文件。
package com.yafaya.kite.vpn

import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.atomic.AtomicLong

internal class SavedConfig(private val directory: File) {
    private companion object {
        val lock = Any()
        val tempSeq = AtomicLong(0L)
    }

    private val configFile = File(directory, "kite-config.json")
    private val namesFile = File(directory, "kite-node-names.json")

    val exists: Boolean
        get() = synchronized(lock) {
            configFile.isFile && configFile.length() > 0L && namesFile.isFile && namesFile.length() > 0L
        }

    val config: String
        get() = synchronized(lock) { configFile.readText() }

    val nodeNames: Map<String, String>
        get() = synchronized(lock) {
            val names = JSONObject(namesFile.readText())
            names.keys().asSequence().associateWith(names::getString)
        }

    fun save(config: String, names: String) = synchronized(lock) {
        directory.mkdirs()
        writeAtomic(configFile, config)
        writeAtomic(namesFile, names)
    }

    fun clear() = synchronized(lock) {
        configFile.delete()
        namesFile.delete()
    }

    private fun writeAtomic(target: File, content: String) {
        val temp = File(directory, "${target.name}.tmp-${tempSeq.incrementAndGet()}")
        try {
            temp.writeText(content)
            try {
                Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            } catch (_: Exception) {
                Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
        } finally {
            if (temp.exists()) temp.delete()
        }
    }
}
