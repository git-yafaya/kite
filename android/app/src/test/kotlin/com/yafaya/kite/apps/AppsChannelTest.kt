package com.yafaya.kite.apps

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.text.CollationKey
import java.text.Collator
import java.util.Locale
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

class AppsChannelTest {
    @get:Rule val folder = TemporaryFolder()

    @Test fun precomputesCollationKeyOncePerAppAndExcludesSelf() {
        val delegate = Collator.getInstance(Locale.CHINA)
        val keyCalls = AtomicInteger(0)
        val countingCollator = object : Collator() {
            override fun compare(source: String, target: String): Int {
                throw AssertionError("排序比较器内不应重复调用 Collator.compare")
            }

            override fun getCollationKey(source: String): CollationKey {
                keyCalls.incrementAndGet()
                return delegate.getCollationKey(source)
            }

            override fun hashCode(): Int = delegate.hashCode()
        }

        val candidates = listOf(
            RawAppInfo("com.yafaya.kite", "Kite", isSystem = false, versionCode = 1L, lastUpdateTime = 10L),
            RawAppInfo("com.demo.zeta", "Zeta", isSystem = false, versionCode = 2L, lastUpdateTime = 20L),
            RawAppInfo("com.demo.alpha", "Alpha", isSystem = true, versionCode = 3L, lastUpdateTime = 30L),
            RawAppInfo("com.demo.twin2", "双开应用", isSystem = false, versionCode = 5L, lastUpdateTime = 50L),
            RawAppInfo("com.demo.twin1", "双开应用", isSystem = false, versionCode = 4L, lastUpdateTime = 40L),
        )

        val result = buildSortedApps("com.yafaya.kite", countingCollator, candidates)
        assertEquals(4, keyCalls.get())
        assertEquals(
            listOf("com.demo.alpha", "com.demo.zeta", "com.demo.twin1", "com.demo.twin2"),
            result.items.map { it["package"] },
        )
        assertEquals(true, result.items.first()["system"])
        assertEquals("com.demo.alpha@3@30", result.stamps["com.demo.alpha"])
        assertFalse(result.stamps.containsKey("com.yafaya.kite"))
    }

    @Test fun listCacheReusesSnapshotUntilPackageInvalidationOrLocaleChange() {
        var loads = 0
        val stamps = mutableMapOf<String, String>()
        val cache = AppListCache(
            load = { locale ->
                loads++
                buildSortedApps(
                    selfPackage = "com.yafaya.kite",
                    collator = Collator.getInstance(locale),
                    candidates = listOf(
                        RawAppInfo("com.demo.app", "App-${locale.language}-$loads", false, loads.toLong(), 100L),
                    ),
                )
            },
            onStampsUpdated = {
                stamps.clear()
                stamps.putAll(it)
            },
        )

        val first = cache.getOrLoad(Locale.SIMPLIFIED_CHINESE)
        val second = cache.getOrLoad(Locale.SIMPLIFIED_CHINESE)
        assertEquals(1, loads)
        assertEquals(first, second)
        assertEquals("com.demo.app@1@100", stamps["com.demo.app"])

        // 系统语言切换时自动刷新应用名称与排序
        val english = cache.getOrLoad(Locale.US)
        assertEquals(2, loads)
        assertEquals("App-en-2", english.single()["label"])

        // 包安装/卸载/覆盖广播触发精准失效
        cache.invalidate()
        val afterBroadcast = cache.getOrLoad(Locale.US)
        assertEquals(3, loads)
        assertEquals("App-en-3", afterBroadcast.single()["label"])
        assertEquals("com.demo.app@3@100", stamps["com.demo.app"])
    }

    @Test fun byteLruCacheEvictsLeastRecentlyUsedAndIsolatesPackagePrefixes() {
        val lru = ByteLruCache(maxBytes = 10)
        lru.put("com.foo@1@1", ByteArray(4) { 1 })
        lru.put("com.foo_extra@1@1", ByteArray(4) { 2 })
        assertEquals(8, lru.sizeBytes)

        // 访问 com.foo 提升热度，随后插入 4 字节应淘汰冷键 com.foo_extra
        assertNotNull(lru.get("com.foo@1@1"))
        lru.put("com.bar@1@1", ByteArray(4) { 3 })
        assertNotNull(lru.get("com.foo@1@1"))
        assertNull(lru.get("com.foo_extra@1@1"))
        assertNotNull(lru.get("com.bar@1@1"))
        assertEquals(8, lru.sizeBytes)

        // 按包名前缀失效 com.foo 时，绝不误伤下划线相邻包名 com.foo_extra
        lru.put("com.foo_extra@1@2", ByteArray(2) { 9 })
        lru.evictPrefix(iconPackagePrefix("com.foo"))
        assertNull(lru.get("com.foo@1@1"))
        assertNotNull(lru.get("com.foo_extra@1@2"))
        assertEquals(6, lru.sizeBytes)
    }

    @Test fun twoLevelIconCacheHitsMemoryThenDiskAndCleansStaleVersions() {
        val diskDir = File(folder.root, ICON_CACHE_DIR)
        val memory = ByteLruCache(maxBytes = 1024)
        var version = 10L
        var updatedAt = 1_000L
        val encodes = AtomicInteger(0)

        val cache = AppIconCache(
            diskDir = diskDir,
            memory = memory,
            resolveStamp = { pkg -> iconCacheKey(pkg, version, updatedAt) },
            encodeIcon = { pkg ->
                val count = encodes.incrementAndGet()
                "webp:$pkg:$version:$count".encodeToByteArray()
            },
        )

        // 首次冷加载：编码并写入 L2 磁盘 + L1 内存
        val first = cache.getOrLoad("com.demo.chat")
        assertEquals(1, encodes.get())
        assertArrayEquals(first, cache.getMemoryCached("com.demo.chat"))
        val firstFile = File(diskDir, "com.demo.chat@10@1000.webp")
        assertTrue(firstFile.isFile)

        // L1 内存被清空后：命中 L2 磁盘并回填 L1，不触发 Bitmap 重绘编码
        memory.clear()
        assertNull(cache.getMemoryCached("com.demo.chat"))
        val fromDisk = cache.getOrLoad("com.demo.chat")
        assertEquals(1, encodes.get())
        assertArrayEquals(first, fromDisk)
        assertArrayEquals(first, cache.getMemoryCached("com.demo.chat"))

        // 应用升级后（收到 PACKAGE_REPLACED 广播失效内存，随后加载新版本）：清理旧版本磁盘残留
        cache.evictMemory("com.demo.chat")
        version = 11L
        updatedAt = 2_000L
        val upgraded = cache.getOrLoad("com.demo.chat")
        assertEquals(2, encodes.get())
        assertEquals("webp:com.demo.chat:11:2", upgraded.decodeToString())
        assertFalse(firstFile.exists())
        assertTrue(File(diskDir, "com.demo.chat@11@2000.webp").isFile)

        // 应用卸载后清理内存与全部磁盘图标，且不影响前缀相似的其他包
        cache.getOrLoad("com.demo.chat_plus")
        cache.evictMemory("com.demo.chat")
        cache.deleteDiskFiles("com.demo.chat")
        assertNull(cache.getMemoryCached("com.demo.chat"))
        assertFalse(File(diskDir, "com.demo.chat@11@2000.webp").exists())
        assertTrue(File(diskDir, "com.demo.chat_plus@11@2000.webp").isFile)
    }

    @Test fun concurrentIconRequestsDeduplicateEncodingOnFourThreads() {
        val diskDir = File(folder.root, ICON_CACHE_DIR)
        val encodes = AtomicInteger(0)
        val entered = CountDownLatch(1)
        val release = CountDownLatch(1)

        val cache = AppIconCache(
            diskDir = diskDir,
            memory = ByteLruCache(),
            resolveStamp = { pkg -> iconCacheKey(pkg, 1L, 500L) },
            encodeIcon = { pkg ->
                encodes.incrementAndGet()
                entered.countDown()
                release.await(2, TimeUnit.SECONDS)
                "webp:$pkg".encodeToByteArray()
            },
        )

        val pool = Executors.newFixedThreadPool(ICON_THREADS)
        try {
            val futures = (1..8).map {
                pool.submit<String> { cache.getOrLoad("com.demo.heavy").decodeToString() }
            }
            assertTrue(entered.await(2, TimeUnit.SECONDS))
            release.countDown()
            val results = futures.map { it.get(2, TimeUnit.SECONDS) }
            assertEquals(List(8) { "webp:com.demo.heavy" }, results)
            assertEquals(1, encodes.get())
        } finally {
            pool.shutdownNow()
        }
    }

    @Test fun submitIfActiveRejectsDetachedOrShutdownExecutorWithoutThrowing() {
        val ran = AtomicInteger(0)
        val pool = Executors.newSingleThreadExecutor()
        try {
            assertFalse(submitIfActive(attached = false, executor = pool) { ran.incrementAndGet() })
            val latch = CountDownLatch(1)
            assertTrue(submitIfActive(attached = true, executor = pool) {
                ran.incrementAndGet()
                latch.countDown()
            })
            assertTrue(latch.await(2, TimeUnit.SECONDS))
            pool.shutdown()
            // 线程池已 shutdown 后收到残余广播或调用时，安全返回 false 而绝不抛 RejectedExecutionException
            assertFalse(submitIfActive(attached = true, executor = pool) { ran.incrementAndGet() })
            assertEquals(1, ran.get())
        } finally {
            pool.shutdownNow()
        }
    }
}
