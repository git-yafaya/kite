// 平台通道的 Kotlin 侧: kite/apps 读取已安装的应用和图标. 约定见 lib/core/installed_apps.dart.
package com.yafaya.kite.apps

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.text.CollationKey
import java.text.Collator
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

internal const val ICON_SIZE = 108
internal const val ICON_WEBP_QUALITY = 90
internal const val ICON_THREADS = 4
internal const val ICON_MEMORY_CACHE_BYTES = 4 * 1024 * 1024
internal const val ICON_CACHE_DIR = "app-icons"

internal data class RawAppInfo(
    val packageName: String,
    val label: String,
    val isSystem: Boolean,
    val versionCode: Long,
    val lastUpdateTime: Long,
)

internal data class CachedAppList(
    val items: List<Map<String, Any>>,
    val stamps: Map<String, String>,
)

/** 使用 `@` 分隔包名与版本戳：Android 包名语法绝不含 `@`，按前缀淘汰时不会误伤 `com.foo_bar`。 */
internal fun iconCacheKey(packageName: String, versionCode: Long, lastUpdateTime: Long): String =
    "${sanitizePackageName(packageName)}@$versionCode@$lastUpdateTime"

internal fun iconPackagePrefix(packageName: String): String =
    "${sanitizePackageName(packageName)}@"

private fun sanitizePackageName(packageName: String): String {
    for (ch in packageName) {
        if (!ch.isLetterOrDigit() && ch != '.' && ch != '_') {
            return buildString(packageName.length) {
                for (c in packageName) append(if (c.isLetterOrDigit() || c == '.' || c == '_') c else '_')
            }
        }
    }
    return packageName
}

/** 预先为每个应用名称计算一次 [CollationKey]（`O(N)`），避免比较器内做 `O(N log N)` 次 ICU 文化解析。 */
internal fun buildSortedApps(
    selfPackage: String,
    collator: Collator,
    candidates: Iterable<RawAppInfo>,
): CachedAppList {
    class Keyed(val key: CollationKey, val info: RawAppInfo)

    val keyed = ArrayList<Keyed>()
    for (app in candidates) {
        if (app.packageName == selfPackage) continue
        keyed.add(Keyed(collator.getCollationKey(app.label), app))
    }
    keyed.sortWith { a, b ->
        val cmp = a.key.compareTo(b.key)
        if (cmp != 0) cmp else a.info.packageName.compareTo(b.info.packageName)
    }
    val items = ArrayList<Map<String, Any>>(keyed.size)
    val stamps = HashMap<String, String>(keyed.size * 4 / 3 + 1)
    for (entry in keyed) {
        val info = entry.info
        items.add(
            HashMap<String, Any>(6).apply {
                put("package", info.packageName)
                put("label", info.label)
                put("system", info.isSystem)
            },
        )
        stamps[info.packageName] = iconCacheKey(info.packageName, info.versionCode, info.lastUpdateTime)
    }
    return CachedAppList(items, stamps)
}

/** 内存缓存应用列表；包安装/卸载/覆盖升级或系统语言变更时精准失效。 */
internal class AppListCache(
    private val load: (Locale) -> CachedAppList,
    private val onStampsUpdated: (Map<String, String>) -> Unit = {},
) {
    private val generation = AtomicLong(0L)
    private var cachedGeneration = -1L
    private var cachedLocale: Locale? = null
    private var cached: CachedAppList? = null

    fun getOrLoad(locale: Locale = Locale.getDefault()): List<Map<String, Any>> {
        synchronized(this) {
            val current = cached
            if (current != null && cachedGeneration == generation.get() && cachedLocale == locale) {
                return current.items
            }
        }
        val stampBefore = generation.get()
        val loaded = load(locale)
        onStampsUpdated(loaded.stamps)
        synchronized(this) {
            // 加载期间若收到包变更广播，只返回本次结果而不写回陈旧快照。
            if (generation.get() == stampBefore) {
                cached = loaded
                cachedGeneration = stampBefore
                cachedLocale = locale
            }
        }
        return loaded.items
    }

    fun invalidate() {
        generation.incrementAndGet()
        synchronized(this) {
            cached = null
            cachedGeneration = -1L
        }
    }
}

internal interface IconMemoryCache {
    fun get(key: String): ByteArray?
    fun put(key: String, value: ByteArray)
    fun evictPrefix(prefix: String)
    fun clear()
}

/** Android 运行时一级内存缓存，直接基于系统 [LruCache] 控制字节上限。 */
private class AndroidIconLruCache(maxBytes: Int = ICON_MEMORY_CACHE_BYTES) : IconMemoryCache {
    private val cache = object : LruCache<String, ByteArray>(maxBytes) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    override fun get(key: String): ByteArray? = cache.get(key)

    override fun put(key: String, value: ByteArray) {
        if (value.isNotEmpty()) cache.put(key, value)
    }

    override fun evictPrefix(prefix: String) {
        for (key in cache.snapshot().keys) {
            if (key.startsWith(prefix)) cache.remove(key)
        }
    }

    override fun clear() = cache.evictAll()
}

/** 纯 JVM 字节容量 LRU 缓存，语义与 [LruCache] 一致，便于本地单元测试直接验证淘汰与前缀失效。 */
internal class ByteLruCache(private val maxBytes: Int = ICON_MEMORY_CACHE_BYTES) : IconMemoryCache {
    private val map = LinkedHashMap<String, ByteArray>(64, 0.75f, true)
    var sizeBytes = 0
        private set

    @Synchronized
    override fun get(key: String): ByteArray? = map[key]

    @Synchronized
    override fun put(key: String, value: ByteArray) {
        if (value.isEmpty()) return
        val previous = map.remove(key)
        if (previous != null) sizeBytes -= previous.size
        if (value.size > maxBytes) return
        map[key] = value
        sizeBytes += value.size
        val iterator = map.entries.iterator()
        while (sizeBytes > maxBytes && iterator.hasNext()) {
            val eldest = iterator.next()
            sizeBytes -= eldest.value.size
            iterator.remove()
        }
    }

    @Synchronized
    override fun evictPrefix(prefix: String) {
        val iterator = map.entries.iterator()
        while (iterator.hasNext()) {
            val entry = iterator.next()
            if (entry.key.startsWith(prefix)) {
                sizeBytes -= entry.value.size
                iterator.remove()
            }
        }
    }

    @Synchronized
    override fun clear() {
        map.clear()
        sizeBytes = 0
    }
}

/** 应用图标二级缓存（一级 4 MiB 内存 LRU + 二级 `cacheDir/app-icons` 落盘 + 同键并发合并）。 */
internal class AppIconCache(
    private val diskDir: File,
    private val memory: IconMemoryCache = ByteLruCache(),
    private val resolveStamp: (String) -> String,
    private val encodeIcon: (String) -> ByteArray,
) {
    private val stamps = ConcurrentHashMap<String, String>()
    private val stripes = Array(32) { Any() }
    private val tempCounter = AtomicLong(0L)

    fun updateStamps(latest: Map<String, String>) {
        stamps.putAll(latest)
    }

    /** 主线程零切换快路径：仅当版本戳与一级内存同时命中时立即返回。 */
    fun getMemoryCached(packageName: String): ByteArray? {
        val key = stamps[packageName] ?: return null
        return memory.get(key)
    }

    fun getOrLoad(packageName: String): ByteArray {
        val key = stamps[packageName] ?: resolveStamp(packageName).also { stamps[packageName] = it }
        memory.get(key)?.let { return it }

        val lock = stripes[(key.hashCode() and Int.MAX_VALUE) % stripes.size]
        synchronized(lock) {
            memory.get(key)?.let { return it }

            val diskFile = File(diskDir, "$key.webp")
            if (diskFile.isFile && diskFile.length() > 0L) {
                val diskBytes = runCatching { diskFile.readBytes() }.getOrNull()
                if (diskBytes != null && diskBytes.isNotEmpty()) {
                    memory.put(key, diskBytes)
                    return diskBytes
                }
            }

            val encoded = encodeIcon(packageName)
            persistToDisk(packageName, key, diskFile, encoded)
            memory.put(key, encoded)
            return encoded
        }
    }

    /** 包变更时立刻清除内存索引与一级缓存，防止界面读到旧版本图标。 */
    fun evictMemory(packageName: String) {
        stamps.remove(packageName)
        memory.evictPrefix(iconPackagePrefix(packageName))
    }

    /** 后台清理该包在磁盘上的历史图标文件。 */
    fun deleteDiskFiles(packageName: String, keepFileName: String? = null) {
        val prefix = iconPackagePrefix(packageName)
        val files = diskDir.listFiles() ?: return
        for (file in files) {
            val name = file.name
            if (name != keepFileName && name.startsWith(prefix)) {
                file.delete()
            }
        }
    }

    private fun persistToDisk(packageName: String, key: String, target: File, bytes: ByteArray) {
        if (bytes.isEmpty()) return
        runCatching {
            diskDir.mkdirs()
            val temp = File(diskDir, "$key.tmp-${tempCounter.incrementAndGet()}")
            try {
                temp.writeBytes(bytes)
                try {
                    Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
                } catch (_: Exception) {
                    Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
                }
            } finally {
                if (temp.exists()) temp.delete()
            }
            deleteDiskFiles(packageName, keepFileName = target.name)
        }
    }
}

/** 引擎解绑与线程池关闭存在并发窗口，统一拦截已关闭执行器的任务投递，避免残余广播或异步调用抛 [RejectedExecutionException]。 */
internal fun submitIfActive(attached: Boolean, executor: ExecutorService, task: () -> Unit): Boolean {
    if (!attached || executor.isShutdown) return false
    return try {
        executor.execute(task)
        true
    } catch (_: RejectedExecutionException) {
        false
    }
}

class AppsChannel : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var channel: MethodChannel
    private lateinit var mainHandler: Handler
    private lateinit var executor: ExecutorService
    private lateinit var listCache: AppListCache
    private lateinit var iconCache: AppIconCache
    private var receiverRegistered = false
    @Volatile private var attached = false

    private val packageReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context, intent: Intent) {
            if (!attached) return
            val pkg = intent.data?.schemeSpecificPart
            listCache.invalidate()
            if (!pkg.isNullOrEmpty()) {
                iconCache.evictMemory(pkg)
                submitIfActive(attached, executor) { iconCache.deleteDiskFiles(pkg) }
            }
        }
    }

    override fun onAttachedToEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        context = engine.applicationContext
        mainHandler = Handler(Looper.getMainLooper())
        val threadIndex = AtomicInteger(0)
        executor = Executors.newFixedThreadPool(ICON_THREADS) { task ->
            Thread(task, "kite-apps-${threadIndex.getAndIncrement()}").apply { isDaemon = true }
        }
        iconCache = AppIconCache(
            diskDir = File(context.cacheDir, ICON_CACHE_DIR),
            memory = AndroidIconLruCache(ICON_MEMORY_CACHE_BYTES),
            resolveStamp = ::queryPackageStamp,
            encodeIcon = ::renderWebpIcon,
        )
        listCache = AppListCache(
            load = ::scanInstalledApps,
            onStampsUpdated = iconCache::updateStamps,
        )
        attached = true
        context.registerReceiver(
            packageReceiver,
            IntentFilter().apply {
                addAction(Intent.ACTION_PACKAGE_ADDED)
                addAction(Intent.ACTION_PACKAGE_REMOVED)
                addAction(Intent.ACTION_PACKAGE_REPLACED)
                addDataScheme("package")
            },
        )
        receiverRegistered = true
        channel = MethodChannel(engine.binaryMessenger, "kite/apps")
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(engine: FlutterPlugin.FlutterPluginBinding) {
        attached = false
        channel.setMethodCallHandler(null)
        if (receiverRegistered) {
            runCatching { context.unregisterReceiver(packageReceiver) }
            receiverRegistered = false
        }
        executor.shutdown()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> {
                submitIfActive(attached, executor) {
                    try {
                        val apps = listCache.getOrLoad(Locale.getDefault())
                        mainHandler.post { if (attached) result.success(apps) }
                    } catch (e: Exception) {
                        mainHandler.post { if (attached) result.error("LIST_FAILED", e.message, null) }
                    }
                }
            }
            "icon" -> {
                val packageName = call.arguments as String
                iconCache.getMemoryCached(packageName)?.let { cached ->
                    result.success(cached)
                    return
                }
                submitIfActive(attached, executor) {
                    try {
                        val bytes = iconCache.getOrLoad(packageName)
                        mainHandler.post { if (attached) result.success(bytes) }
                    } catch (e: Exception) {
                        mainHandler.post { if (attached) result.error("ICON_FAILED", e.message, null) }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    /** 能联网的应用, 按名称排序, 不含 Kite 自己. */
    private fun scanInstalledApps(locale: Locale): CachedAppList {
        val pm = context.packageManager
        val selfPackage = context.packageName
        val collator = Collator.getInstance(locale)
        val installed = pm.getInstalledPackages(PackageManager.GET_PERMISSIONS)
        val candidates = ArrayList<RawAppInfo>(installed.size)
        for (pkg in installed) {
            if (pkg.packageName == selfPackage) continue
            val permissions = pkg.requestedPermissions ?: continue
            if (!permissions.contains(Manifest.permission.INTERNET)) continue
            val app = pkg.applicationInfo ?: continue
            candidates.add(
                RawAppInfo(
                    packageName = pkg.packageName,
                    label = app.loadLabel(pm).toString(),
                    isSystem = app.flags and ApplicationInfo.FLAG_SYSTEM != 0,
                    versionCode = pkg.longVersionCode,
                    lastUpdateTime = pkg.lastUpdateTime,
                ),
            )
        }
        return buildSortedApps(selfPackage, collator, candidates)
    }

    private fun queryPackageStamp(packageName: String): String {
        val info = context.packageManager.getPackageInfo(packageName, 0)
        return iconCacheKey(packageName, info.longVersionCode, info.lastUpdateTime)
    }

    private fun renderWebpIcon(packageName: String): ByteArray {
        val drawable = context.packageManager.getApplicationIcon(packageName)
        val bitmap = Bitmap.createBitmap(ICON_SIZE, ICON_SIZE, Bitmap.Config.ARGB_8888)
        return try {
            drawable.setBounds(0, 0, ICON_SIZE, ICON_SIZE)
            drawable.draw(Canvas(bitmap))
            ByteArrayOutputStream(4096).also {
                bitmap.compress(Bitmap.CompressFormat.WEBP_LOSSY, ICON_WEBP_QUALITY, it)
            }.toByteArray()
        } finally {
            bitmap.recycle()
        }
    }
}
