package com.yafaya.kite.vpn

import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class SavedConfigTest {
    @get:Rule val folder = TemporaryFolder()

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
            val set = route.getJSONArray("rule_set").getJSONObject(i)
            assertEquals("local", set.getString("type"))
            assertEquals("rule-sets/$tag.srs", set.getString("path"))
            assertFalse(set.has("url"))
        }
        assertEquals(mapOf("n1" to "甲", "n2" to "乙"), saved.nodeNames)
        saved.upgrade { error("重复迁移") }
    }

    @Test fun skipEmptyOrAlreadySaved() {
        val saved = SavedConfig(folder.root)
        saved.upgrade { error("没有节点") }
        assertFalse(saved.exists)
        saved.save("{}", """{"n":"新节点"}""")
        saved.upgrade { error("已包含名称") }
        assertEquals("新节点", saved.nodeNames["n"])
        saved.clear()
        assertFalse(saved.exists)
        assertFalse(File(folder.root, "kite-node-names.json").exists())
    }
}
