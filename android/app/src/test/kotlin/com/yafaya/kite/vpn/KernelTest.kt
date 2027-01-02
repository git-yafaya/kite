package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class KernelTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun syncRuleSetsSkipsUnchangedApkAndRecopiesOnUpgradeOrMissingFile() {
        val dir = File(folder.root, RULE_SETS)
        val names = arrayOf("geosite-cn.srs", "geoip-cn.srs")
        var reads = 0
        var payloadPrefix = "v1"

        fun sync(version: Long) = syncRuleSets(
            directory = dir,
            version = version,
            names = names,
            openAsset = { name ->
                reads++
                "$payloadPrefix:$name".byteInputStream()
            },
        )

        sync(1000L)
        assertEquals(2, reads)
        assertEquals("v1:geosite-cn.srs", File(dir, "geosite-cn.srs").readText())

        // 未升级且文件齐全时跳过冷启动磁盘拷贝
        sync(1000L)
        assertEquals(2, reads)

        // 任一名单文件缺失或被清空时重新补齐
        File(dir, "geoip-cn.srs").writeBytes(ByteArray(0))
        sync(1000L)
        assertEquals(4, reads)
        assertEquals("v1:geoip-cn.srs", File(dir, "geoip-cn.srs").readText())

        // APK 更新后覆盖写入新版随包名单
        payloadPrefix = "v2"
        sync(2000L)
        assertEquals(6, reads)
        assertEquals("v2:geosite-cn.srs", File(dir, "geosite-cn.srs").readText())
    }
}
