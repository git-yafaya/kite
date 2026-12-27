package com.yafaya.kite.vpn

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class SavedConfigTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun rejectCredentialsInSavedHostBeforeStartingEvenWhenAnotherNodeIsSelected() {
        val saved = SavedConfig(folder.root)
        for (type in listOf("hysteria2", "vless")) {
            val config = """{"outbounds":[
                {"type":"selector","default":"good"},
                {"type":"hysteria2","tag":"good","server":"node.example","password":"demo@123"},
                {"type":"$type","tag":"bad","server":"fixture@"}
            ],"route":{"rule_set":[{"initial_path":"rule-sets/geosite-cn.srs"}]}}"""
            saved.save(config, """{"good":"JP@东京","bad":"fixture@"}""")
            saved.upgrade { error("已有启动配置") }
            val error = assertThrows(IllegalArgumentException::class.java) {
                parseLaunchConfig(saved.config)
            }
            assertFalse(error.message!!.contains("fixture"))
            assertEquals(config, saved.config)
            saved.save(config.replace("fixture@", "other.example"), """{"good":"JP@东京","bad":"已修复"}""")
            val nodes = parseLaunchConfig(saved.config).getJSONArray("outbounds")
            assertEquals("good", nodes.getJSONObject(0).getString("default"))
            assertEquals("demo@123", nodes.getJSONObject(1).getString("password"))
        }
    }

    @Test fun upgradeBeforeFirstTileClick() {
        val file = folder.newFile("kite-config.json")
        file.writeText("""{
            "outbounds":[{"type":"selector","default":"n2"},{"type":"hysteria2","tag":"n2","detour":"direct"}],
            "http_clients":[{"tag":"rule-set","detour":"proxy"}],
            "route":{"default_http_client":"rule-set","final":"proxy","rule_set":[
                {"type":"remote","tag":"geosite-cn","format":"binary","url":"https://example.com/sites"},
                {"type":"remote","tag":"geoip-cn","format":"binary","url":"https://example.com/ips"}
            ]}
        }""")
        val saved = SavedConfig(folder.root)
        saved.upgrade { """[{"id":"n1","name":"甲"},{"id":"n2","name":"乙"}]""" }
        val config = JSONObject(saved.config)
        val route = config.getJSONObject("route")
        assertFalse(config.has("http_clients"))
        assertFalse(route.has("default_http_client"))
        assertEquals("proxy", route.getString("final"))
        assertEquals("n2", config.getJSONArray("outbounds").getJSONObject(0).getString("default"))
        assertFalse(config.getJSONArray("outbounds").getJSONObject(1).has("detour"))
        for ((i, tag) in listOf("geosite-cn", "geoip-cn").withIndex()) {
            assertUpdating(route.getJSONArray("rule_set").getJSONObject(i), tag)
        }
        assertEquals(mapOf("n1" to "甲", "n2" to "乙"), saved.nodeNames)
        saved.upgrade { error("重复迁移") }
    }

    @Test fun upgradeBundledRulesAndKeepNodeNames() {
        val saved = SavedConfig(folder.root)
        saved.save("""{
            "outbounds":[{"type":"selector","default":"n1"}],
            "route":{"rules":[{"domain_suffix":"demo.example","outbound":"direct"}],"rule_set":[
                {"type":"local","tag":"geosite-cn","format":"binary","path":"rule-sets/geosite-cn.srs"},
                {"type":"local","tag":"geoip-cn","format":"binary","path":"rule-sets/geoip-cn.srs"},
                {"type":"local","tag":"geosite-category-ads-all","format":"binary","path":"rule-sets/geosite-category-ads-all.srs"}
            ]}
        }""", """{"n1":"已保存的名称"}""")
        saved.upgrade { error("不能覆盖 0.2.0 已保存的名称") }
        val config = JSONObject(saved.config)
        val route = config.getJSONObject("route")
        assertEquals("demo.example", route.getJSONArray("rules").getJSONObject(0).getString("domain_suffix"))
        assertEquals("n1", config.getJSONArray("outbounds").getJSONObject(0).getString("default"))
        for ((i, tag) in listOf("geosite-cn", "geoip-cn", "geosite-category-ads-all").withIndex()) {
            assertUpdating(route.getJSONArray("rule_set").getJSONObject(i), tag)
        }
        assertEquals(mapOf("n1" to "已保存的名称"), saved.nodeNames)
        val upgraded = saved.config
        saved.upgrade { error("重复迁移") }
        assertEquals(upgraded, saved.config)
    }

    private fun assertUpdating(set: JSONObject, tag: String) {
        val source = if (tag == "geoip-cn") "sing-geoip" else "sing-geosite"
        assertEquals("remote", set.getString("type"))
        assertEquals(tag, set.getString("tag"))
        assertEquals("binary", set.getString("format"))
        assertEquals("rule-sets/$tag.srs", set.getString("initial_path"))
        assertEquals("https://raw.githubusercontent.com/SagerNet/$source/rule-set/$tag.srs", set.getString("url"))
        assertEquals("proxy", set.getJSONObject("http_client").getString("detour"))
        assertEquals("1d", set.getString("update_interval"))
        assertFalse(set.has("path"))
    }

    @Test fun skipEmptyAndClearSaved() {
        val saved = SavedConfig(folder.root)
        saved.upgrade { error("没有节点") }
        assertFalse(saved.exists)
        saved.save("{}", """{"n":"新节点"}""")
        assertEquals("新节点", saved.nodeNames["n"])
        saved.clear()
        assertFalse(saved.exists)
        assertFalse(File(folder.root, "kite-node-names.json").exists())
    }
}
