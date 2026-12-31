package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class SavedConfigTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun saveAndClear() {
        val saved = SavedConfig(folder.root)
        assertFalse(saved.exists)
        saved.save("{}", """{"n":"新节点"}""")
        assertEquals("{}", saved.config)
        assertEquals(mapOf("n" to "新节点"), saved.nodeNames)
        saved.clear()
        assertFalse(saved.exists)
        assertFalse(File(folder.root, "kite-node-names.json").exists())
    }
}
