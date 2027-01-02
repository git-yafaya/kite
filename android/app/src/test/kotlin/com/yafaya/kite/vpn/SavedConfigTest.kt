package com.yafaya.kite.vpn

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class SavedConfigTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun saveAndClear() {
        val saved = SavedConfig(folder.root)
        assertFalse(saved.exists)
        saved.save("{}", """{"n":"新节点"}""")
        assertTrue(saved.exists)
        assertEquals("{}", saved.config)
        assertEquals(mapOf("n" to "新节点"), saved.nodeNames)

        // 缺少节点名文件时 exists 必须返回 false，防止启动时读文件崩溃
        File(folder.root, "kite-node-names.json").delete()
        assertFalse(saved.exists)

        saved.clear()
        assertFalse(saved.exists)
        assertFalse(File(folder.root, "kite-node-names.json").exists())
    }

    @Test fun concurrentSaveAndReadNeverExposeTruncatedJson() {
        val saved = SavedConfig(folder.root)
        saved.save("""{"round":0}""", """{"n":"节点0"}""")
        val done = AtomicBoolean(false)
        val pool = Executors.newFixedThreadPool(2)
        try {
            val writer = pool.submit {
                for (i in 1..200) {
                    saved.save("""{"round":$i}""", """{"n":"节点$i"}""")
                }
                done.set(true)
            }
            val reader = pool.submit {
                while (!done.get()) {
                    assertTrue(saved.exists)
                    assertTrue(saved.config.startsWith("""{"round":"""))
                    assertTrue(saved.nodeNames["n"]!!.startsWith("节点"))
                }
            }
            writer.get(5, TimeUnit.SECONDS)
            reader.get(5, TimeUnit.SECONDS)
            assertEquals(
                setOf("kite-config.json", "kite-node-names.json"),
                folder.root.listFiles()!!.map { it.name }.toSet(),
            )
        } finally {
            pool.shutdownNow()
        }
    }
}
