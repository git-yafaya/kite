// 跟踪系统默认网络 (排除 VPN 自身), 变化时告诉内核出站该走哪个网卡.
package com.yafaya.kite.vpn

import android.content.Context
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import io.nekohasekai.libbox.InterfaceUpdateListener
import java.net.NetworkInterface

// 整个进程共用一个回调线程.
private val callbackHandler by lazy { Handler(HandlerThread("kite-network").apply { start() }.looper) }

class DefaultNetworkMonitor(
    context: Context,
    onNetworkChanged: (Network?) -> Unit = {},
) {
    private val connectivity = context.getSystemService(ConnectivityManager::class.java)

    // registerDefaultNetworkCallback 会把 VPN 自己报成默认网络, 所以改为请求最合适的网络;
    // NetworkRequest.Builder 默认带 NOT_VPN, 结果不会是 VPN.
    private val request = NetworkRequest.Builder()
        .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_RESTRICTED)
        .build()

    @Volatile private var listener: InterfaceUpdateListener? = null
    private var registered = false

    private val tracker = DefaultInterfaceTracker<Network>(
        resolveIndex = { name -> runCatching { NetworkInterface.getByName(name)?.index }.getOrNull() },
        onInterfaceChanged = { name, index, isExpensive, isConstrained ->
            listener?.updateDefaultInterface(name, index, isExpensive, isConstrained)
        },
        onNetworkChanged = onNetworkChanged,
    )

    /** 当前的系统网络, 断网时为 null. 内核的线程也会读. */
    val network: Network?
        get() = tracker.network

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) = tracker.onAvailable(network)

        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) =
            tracker.onCapabilitiesChanged(
                network,
                networkCapabilities.isMeteredCapability(),
                isConstrainedNetwork(connectivity, networkCapabilities),
            )

        override fun onLinkPropertiesChanged(network: Network, linkProperties: LinkProperties) =
            tracker.onLinkPropertiesChanged(network, linkProperties.interfaceName)

        override fun onLost(network: Network) = tracker.onLost(network)
    }

    @Synchronized
    fun start(listener: InterfaceUpdateListener) {
        if (registered) {
            runCatching { connectivity.unregisterNetworkCallback(callback) }
            registered = false
        }
        this.listener = listener
        // 内核启动时就要知道出站网卡, 先同步报一次当前网络, 之后由回调跟进变化.
        val active = connectivity.activeNetwork
        val caps = active?.let(connectivity::getNetworkCapabilities)
            ?.takeUnless { it.hasTransport(NetworkCapabilities.TRANSPORT_VPN) }
        val initialNetwork = if (caps != null) active else null
        val initialInterface = initialNetwork?.let(connectivity::getLinkProperties)?.interfaceName
        tracker.start(
            initialNetwork = initialNetwork,
            initialInterface = initialInterface,
            initialExpensive = caps?.isMeteredCapability() ?: false,
            initialConstrained = caps?.let { isConstrainedNetwork(connectivity, it) } ?: false,
        )
        connectivity.registerBestMatchingNetworkCallback(request, callback, callbackHandler)
        registered = true
    }

    @Synchronized
    fun stop() {
        listener = null
        tracker.stop()
        if (registered) {
            registered = false
            runCatching { connectivity.unregisterNetworkCallback(callback) }
        }
    }
}

internal fun NetworkCapabilities.isMeteredCapability(): Boolean =
    !hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) &&
        !hasCapability(NetworkCapabilities.NET_CAPABILITY_TEMPORARILY_NOT_METERED)

internal fun isConstrainedNetwork(connectivity: ConnectivityManager, caps: NetworkCapabilities): Boolean =
    connectivity.restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED ||
        (Build.VERSION.SDK_INT >= Build.VERSION_CODES.BAKLAVA &&
            !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_BANDWIDTH_CONSTRAINED))

internal class DefaultInterfaceTracker<N : Any>(
    private val resolveIndex: (String) -> Int?,
    private val onInterfaceChanged: (name: String, index: Int, isExpensive: Boolean, isConstrained: Boolean) -> Unit,
    private val onNetworkChanged: (N?) -> Unit = {},
) {
    private data class Reported<N>(
        val network: N,
        val name: String,
        val index: Int,
        val isExpensive: Boolean,
        val isConstrained: Boolean,
    )

    private var running = false
    @Volatile var network: N? = null
        private set
    private var interfaceName: String? = null
    private var interfaceIndex: Int? = null
    private var isExpensive = false
    private var isConstrained = false
    private var lastReported: Reported<N>? = null

    @Synchronized
    fun start(
        initialNetwork: N?,
        initialInterface: String?,
        initialExpensive: Boolean,
        initialConstrained: Boolean,
    ) {
        resetState()
        running = true
        if (initialNetwork != null) {
            network = initialNetwork
            isExpensive = initialExpensive
            isConstrained = initialConstrained
            onNetworkChanged(initialNetwork)
            if (initialInterface != null) {
                updateInterface(initialNetwork, initialInterface)
            }
        }
    }

    @Synchronized
    fun stop() {
        running = false
        resetState()
    }

    @Synchronized
    fun onAvailable(newNetwork: N) {
        if (!running || network == newNetwork) return
        network = newNetwork
        interfaceName = null
        interfaceIndex = null
        isExpensive = false
        isConstrained = false
        onNetworkChanged(newNetwork)
    }

    @Synchronized
    fun onCapabilitiesChanged(target: N, expensive: Boolean, constrained: Boolean) {
        if (!running || network != target) return
        isExpensive = expensive
        isConstrained = constrained
        emitIfReady()
    }

    @Synchronized
    fun onLinkPropertiesChanged(target: N, name: String?) {
        if (!running || network != target || name == null) return
        updateInterface(target, name)
    }

    @Synchronized
    fun onLost(lostNetwork: N) {
        // 新网络可能先于旧网络的 onLost 到达, 只有丢失的是当前网络时才能置空并通知断网.
        if (!running || network != lostNetwork) return
        resetState()
        running = true
        onNetworkChanged(null)
        onInterfaceChanged("", -1, false, false)
    }

    private fun updateInterface(target: N, name: String) {
        if (name != interfaceName || interfaceIndex == null) {
            val resolved = resolveIndex(name) ?: return
            interfaceName = name
            interfaceIndex = resolved
        }
        if (network == target) emitIfReady()
    }

    private fun emitIfReady() {
        val current = network ?: return
        val name = interfaceName ?: return
        val index = interfaceIndex ?: return
        val next = Reported(current, name, index, isExpensive, isConstrained)
        if (next == lastReported) return
        lastReported = next
        onInterfaceChanged(name, index, isExpensive, isConstrained)
    }

    private fun resetState() {
        network = null
        interfaceName = null
        interfaceIndex = null
        isExpensive = false
        isConstrained = false
        lastReported = null
    }
}
