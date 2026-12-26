// 跟踪系统默认网络 (排除 VPN 自身), 变化时告诉内核出站该走哪个网卡.
package com.yafaya.kite.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Handler
import android.os.HandlerThread
import io.nekohasekai.libbox.InterfaceUpdateListener
import java.net.NetworkInterface

// 整个进程共用一个回调线程.
private val callbackHandler by lazy { Handler(HandlerThread("kite-network").apply { start() }.looper) }

class DefaultNetworkMonitor(context: Context) {
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)

    // registerDefaultNetworkCallback 会把 VPN 自己报成默认网络, 所以改为请求最合适的网络;
    // NetworkRequest.Builder 默认带 NOT_VPN, 结果不会是 VPN.
    private val request = NetworkRequest.Builder()
        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        .build()

    private var listener: InterfaceUpdateListener? = null

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) = report(linkProperties)

        override fun onLost(network: Network) {
            listener?.updateDefaultInterface("", -1, false, false)
        }
    }

    fun start(listener: InterfaceUpdateListener) {
        this.listener = listener
        // 内核启动时就要知道出站网卡, 先同步报一次当前网络, 之后由回调跟进变化.
        connectivity.activeNetwork
            ?.takeUnless { connectivity.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ?: true }
            ?.let { connectivity.getLinkProperties(it) }
            ?.let(::report)
        connectivity.registerBestMatchingNetworkCallback(request, callback, callbackHandler)
    }

    fun stop() {
        connectivity.unregisterNetworkCallback(callback)
        listener = null
    }

    private fun report(linkProperties: LinkProperties) {
        val name = linkProperties.interfaceName ?: return
        val index = NetworkInterface.getByName(name)?.index ?: return
        listener?.updateDefaultInterface(name, index, false, false)
    }
}
