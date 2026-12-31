package net.potafree.shinphony.platform.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import net.potafree.shinphony.core.connect.NetworkPathKind
import net.potafree.shinphony.core.connect.NetworkPathState
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

class AndroidConnectivityMonitor(
    private val connectivityManager: ConnectivityManager,
) {
    constructor(context: Context) : this(
        context.applicationContext.getSystemService(ConnectivityManager::class.java),
    )

    private val registered = AtomicBoolean(false)
    private val generation = AtomicLong(0L)
    private val lock = Any()

    @Volatile
    private var currentNetwork: Network? = null

    private val _state = MutableStateFlow(NetworkPathState())
    val state: StateFlow<NetworkPathState> = _state.asStateFlow()

    private val callback = object : ConnectivityManager.NetworkCallback() {
        override fun onAvailable(network: Network) {
            val caps = runCatching { connectivityManager.getNetworkCapabilities(network) }.getOrNull()
            synchronized(lock) {
                currentNetwork = network
                updateStateLocked(
                    kind = classifyKind(caps),
                    isMetered = isMetered(caps),
                    forceBump = true,
                )
            }
        }

        override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
            synchronized(lock) {
                val switched = currentNetwork != network
                currentNetwork = network
                updateStateLocked(
                    kind = classifyKind(networkCapabilities),
                    isMetered = isMetered(networkCapabilities),
                    forceBump = switched,
                )
            }
        }

        override fun onLost(network: Network) {
            synchronized(lock) {
                if (currentNetwork != null && currentNetwork != network) {
                    return
                }
                currentNetwork = null
                updateStateLocked(
                    kind = NetworkPathKind.OFFLINE,
                    isMetered = false,
                    forceBump = true,
                )
            }
        }

        override fun onUnavailable() {
            synchronized(lock) {
                currentNetwork = null
                updateStateLocked(
                    kind = NetworkPathKind.OFFLINE,
                    isMetered = false,
                    forceBump = true,
                )
            }
        }
    }

    fun start() {
        if (!registered.compareAndSet(false, true)) return
        snapshotActiveNetwork()
        try {
            connectivityManager.registerDefaultNetworkCallback(callback)
        } catch (t: Throwable) {
            registered.set(false)
            throw t
        }
    }

    fun stop() {
        if (!registered.compareAndSet(true, false)) return
        runCatching {
            connectivityManager.unregisterNetworkCallback(callback)
        }
    }

    private fun snapshotActiveNetwork() {
        val active = runCatching { connectivityManager.activeNetwork }.getOrNull()
        val caps = active?.let { net ->
            runCatching { connectivityManager.getNetworkCapabilities(net) }.getOrNull()
        }
        synchronized(lock) {
            currentNetwork = active
            val kind = if (active == null) NetworkPathKind.OFFLINE else classifyKind(caps)
            updateStateLocked(kind = kind, isMetered = isMetered(caps), forceBump = false)
        }
    }

    private fun updateStateLocked(kind: NetworkPathKind, isMetered: Boolean, forceBump: Boolean) {
        val prev = _state.value
        val changed = prev.kind != kind || prev.isMetered != isMetered
        if (!changed && !forceBump) return
        val nextGen = generation.incrementAndGet()
        _state.value = NetworkPathState(
            kind = kind,
            isMetered = isMetered,
            generation = nextGen,
        )
    }

    private fun classifyKind(caps: NetworkCapabilities?): NetworkPathKind {
        if (caps == null) return NetworkPathKind.ONLINE_OTHER
        return when {
            caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) -> NetworkPathKind.ONLINE_WIFI
            caps.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) -> NetworkPathKind.ONLINE_CELLULAR
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) -> NetworkPathKind.ONLINE_OTHER
            else -> NetworkPathKind.ONLINE_OTHER
        }
    }

    private fun isMetered(caps: NetworkCapabilities?): Boolean {
        if (caps == null) return false
        return !caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }
}
