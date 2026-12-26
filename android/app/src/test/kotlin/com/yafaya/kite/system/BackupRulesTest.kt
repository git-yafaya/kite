package com.yafaya.kite.system

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class BackupRulesTest {
    @Test fun systemTransfersExcludePrivateData() {
        val parser = DocumentBuilderFactory.newInstance().newDocumentBuilder()
        val manifest = parser.parse(File("src/main/AndroidManifest.xml"))
        val app = manifest.getElementsByTagName("application").item(0) as Element
        assertEquals("false", app.getAttribute("android:allowBackup"))
        val resource = app.getAttribute("android:dataExtractionRules")
        assertTrue(resource.startsWith("@xml/"))
        val rules = parser.parse(File("src/main/res/${resource.removePrefix("@")}.xml"))
        for (mode in listOf("cloud-backup", "device-transfer")) {
            val section = rules.getElementsByTagName(mode).item(0) as Element
            val excludes = section.getElementsByTagName("exclude")
            val domains = buildSet {
                for (i in 0 until excludes.length) {
                    val rule = excludes.item(i) as Element
                    if (rule.getAttribute("path") == ".") add(rule.getAttribute("domain"))
                }
            }
            // Android 单独遍历 files 和 shared_prefs，只排除 root 仍会打包这些文件。
            assertTrue(mode, domains.containsAll(listOf("root", "file", "sharedpref")))
        }
    }
}
