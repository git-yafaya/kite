// libbox PlatformInterface 中与 VPN 无关的部分: 用不到的功能一律报不支持, 网络信息从系统读取.
package com.yafaya.kite.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.system.OsConstants
import android.util.Log
import io.nekohasekai.libbox.BridgeOptions
import io.nekohasekai.libbox.BridgeSession
import io.nekohasekai.libbox.ConnectionOwner
import io.nekohasekai.libbox.InterfaceUpdateListener
import io.nekohasekai.libbox.Libbox
import io.nekohasekai.libbox.LocalDNSTransport
import io.nekohasekai.libbox.NeighborUpdateListener
import io.nekohasekai.libbox.NetworkInterfaceIterator
import io.nekohasekai.libbox.Notification
import io.nekohasekai.libbox.PlatformInterface
import io.nekohasekai.libbox.PlatformUser
import io.nekohasekai.libbox.ShellSession
import io.nekohasekai.libbox.StringIterator
import io.nekohasekai.libbox.WIFIState
import java.net.NetworkInterface
import java.net.SocketException
import io.nekohasekai.libbox.NetworkInterface as LibboxInterface

interface PlatformDefaults : PlatformInterface {
    val context: Context
    val networkMonitor: DefaultNetworkMonitor

    override fun usePlatformAutoDetectInterfaceControl() = true

    override fun startDefaultInterfaceMonitor(listener: InterfaceUpdateListener) = networkMonitor.start(listener)

    override fun closeDefaultInterfaceMonitor(listener: InterfaceUpdateListener) = networkMonitor.stop()

    override fun getInterfaces(): NetworkInterfaceIterator {
        val connectivity = context.getSystemService(ConnectivityManager::class.java)
        val systemInterfaces = runCatching { NetworkInterface.getNetworkInterfaces()?.toList() }
            .getOrNull()
            ?.associateBy { it.name }
            ?: emptyMap()
        val result = connectivity.allNetworks.mapNotNull { network ->
            val link = connectivity.getLinkProperties(network) ?: return@mapNotNull null
            val caps = connectivity.getNetworkCapabilities(network) ?: return@mapNotNull null
            val system = systemInterfaces[link.interfaceName] ?: return@mapNotNull null
            // 重载时旧的 VPN 网卡随时会消失, 读它会抛异常. 跳过它, 否则内核拿不到任何网卡, 一直连不上网
            try {
                LibboxInterface().apply {
                    index = system.index
                    mtu = system.mtu
                    name = system.name
                    // 链路本地 IPv6 带 %网卡 后缀, 内核用 netip.MustParsePrefix 解析, 带后缀会 panic
                    addresses = StringList(system.interfaceAddresses.mapNotNull { addr ->
                        addr.address?.hostAddress?.let { "${it.substringBefore('%')}/${addr.networkPrefixLength}" }
                    })
                    flags = interfaceFlags(caps, system)
                    type = interfaceType(caps)
                    dnsServer = StringList(link.dnsServers.mapNotNull { it.hostAddress })
                    gateway = StringList(link.routes.filter { it.destination.prefixLength == 0 && it.gateway != null && !it.gateway!!.isAnyLocalAddress }.mapNotNull { it.gateway!!.hostAddress })
                    metered = caps.isMeteredCapability()
                }
            } catch (e: SocketException) {
                Log.w("Kite", "skip vanished interface ${system.name}", e)
                null
            }
        }
        return InterfaceList(result)
    }

    override fun underNetworkExtension() = false

    override fun underAppStore() = false

    override fun includeAllNetworks() = false

    override fun clearDNSCache() {}

    override fun localDNSTransport(): LocalDNSTransport = SystemDns(networkMonitor)

    override fun readWIFIState(): WIFIState? = null

    override fun registerMyInterface(name: String) {}

    override fun sendNotification(notification: Notification) {}

    override fun cancelNotification(identifier: String, typeID: Int) {}

    // 内核在安卓上每个连接都会来查所属应用, 报错会让它每次记一行日志. -1 表示未知, 它就不记; Go 侧只同步读取字段, 复用单例消除高频跨 JNI 分配与引用跟踪抖动.
    override fun findConnectionOwner(ipProtocol: Int, sourceAddress: String, sourcePort: Int, destinationAddress: String, destinationPort: Int): ConnectionOwner =
        unknownConnectionOwner

    override fun startNeighborMonitor(listener: NeighborUpdateListener): Unit = unsupported("neighbor monitor")

    override fun closeNeighborMonitor(listener: NeighborUpdateListener) {}

    override fun usePlatformShell() = false

    override fun checkPlatformShell(): Unit = unsupported("platform shell")

    override fun openShellSession(user: PlatformUser, command: String, environ: StringIterator, term: String, rows: Int, cols: Int): ShellSession =
        unsupported("shell session")

    override fun lookupUser(username: String): PlatformUser = unsupported("lookup user")

    override fun lookupSFTPServer(): String = unsupported("sftp server")

    override fun readSystemSSHHostKey(): String = unsupported("ssh host key")

    override fun tailscaleHostname() = ""

    override fun usePlatformBridge() = false

    override fun createBridge(options: BridgeOptions): BridgeSession = unsupported("bridge")
}

private val unknownConnectionOwner by lazy { ConnectionOwner().apply { userId = -1 } }

private fun interfaceType(caps: NetworkCapabilities) = when {
    caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> Libbox.InterfaceTypeWIFI
    caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> Libbox.InterfaceTypeCellular
    caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) -> Libbox.InterfaceTypeEthernet
    else -> Libbox.InterfaceTypeOther
}

private fun interfaceFlags(caps: NetworkCapabilities, system: NetworkInterface): Int {
    var flags = 0
    if (caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)) flags = OsConstants.IFF_UP or OsConstants.IFF_RUNNING
    if (system.isLoopback) flags = flags or OsConstants.IFF_LOOPBACK
    if (system.isPointToPoint) flags = flags or OsConstants.IFF_POINTOPOINT
    if (system.supportsMulticast()) flags = flags or OsConstants.IFF_MULTICAST
    return flags
}

/** gomobile 的迭代器接口只能由调用方实现, 这里用 List 包一层. */
class StringList(private val items: List<String>) : StringIterator {
    private var position = 0

    override fun len() = items.size

    override fun hasNext() = position < items.size

    override fun next() = items[position++]
}

private class InterfaceList(private val items: List<LibboxInterface>) : NetworkInterfaceIterator {
    private var position = 0

    override fun hasNext() = position < items.size

    override fun next() = items[position++]
}
