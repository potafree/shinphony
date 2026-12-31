package net.potafree.shinphony.platform.network

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.connect.NetworkPathKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowNetworkCapabilities

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class AndroidConnectivityMonitorTest {

    @Test
    fun monitorTracksWifiCellularOfflineTransitionsAndUnregistersCleanly() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val cm = context.getSystemService(ConnectivityManager::class.java)
        val shadowCm = shadowOf(cm)

        val monitor = AndroidConnectivityMonitor(cm)
        monitor.start()
        assertEquals(1, shadowCm.networkCallbacks.size)
        val callback = shadowCm.networkCallbacks.first()
        val activeNetwork = cm.activeNetwork!!

        // Simulate unmetered Wi-Fi
        val wifiCaps = ShadowNetworkCapabilities.newInstance()
        shadowOf(wifiCaps).addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
        shadowOf(wifiCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        shadowOf(wifiCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
        callback.onCapabilitiesChanged(activeNetwork, wifiCaps)

        val wifiState = monitor.state.value
        assertEquals(NetworkPathKind.ONLINE_WIFI, wifiState.kind)
        assertFalse(wifiState.isMetered)
        assertTrue(wifiState.isOnline)
        val wifiGen = wifiState.generation

        // Simulate metered Cellular
        val cellCaps = ShadowNetworkCapabilities.newInstance()
        shadowOf(cellCaps).addTransportType(NetworkCapabilities.TRANSPORT_CELLULAR)
        shadowOf(cellCaps).addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
        callback.onCapabilitiesChanged(activeNetwork, cellCaps)

        val cellState = monitor.state.value
        assertEquals(NetworkPathKind.ONLINE_CELLULAR, cellState.kind)
        assertTrue(cellState.isMetered)
        assertTrue(cellState.generation > wifiGen)

        // Simulate network loss
        callback.onLost(activeNetwork)
        val offlineState = monitor.state.value
        assertEquals(NetworkPathKind.OFFLINE, offlineState.kind)
        assertFalse(offlineState.isOnline)
        assertTrue(offlineState.generation > cellState.generation)

        // Stop unregisters cleanly and is idempotent
        monitor.stop()
        assertEquals(0, shadowCm.networkCallbacks.size)
        monitor.stop()
        assertEquals(0, shadowCm.networkCallbacks.size)
    }
}
