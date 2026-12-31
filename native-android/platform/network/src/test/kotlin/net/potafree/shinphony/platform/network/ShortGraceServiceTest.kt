package net.potafree.shinphony.platform.network

import android.content.Context
import android.content.ContextWrapper
import android.content.Intent
import android.content.pm.ServiceInfo
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import net.potafree.shinphony.core.connect.BackgroundGraceCoordinator
import net.potafree.shinphony.core.connect.BackgroundGracePhase
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
@OptIn(ExperimentalCoroutinesApi::class)
class ShortGraceServiceTest {

    @After
    fun tearDown() {
        ShortGraceService.clearCallbacks()
    }

    @Test
    fun onTimeoutNotifiesCoordinatorAndStopsSelfImmediately() {
        var disconnected = false
        val coordinator = BackgroundGraceCoordinator(
            onDisconnectAll = { disconnected = true },
        )
        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = false)
        ShortGraceService.bindCoordinator(coordinator)

        val controller = Robolectric.buildService(ShortGraceService::class.java).create()
        val service = controller.get()
        service.onStartCommand(
            Intent().apply {
                putExtra(ShortGraceService.EXTRA_TITLE, "Keeping SSH alive")
                putExtra(ShortGraceService.EXTRA_BODY, "Grace window active")
            },
            0,
            1,
        )

        service.onTimeout(1, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)

        assertTrue(disconnected)
        assertEquals(BackgroundGracePhase.DISCONNECTED, coordinator.phase.value)
        assertTrue(shadowOf(service).isStoppedBySelf)
        controller.destroy()
    }

    @Test
    fun hard120SecondCapFiresGraceTimeoutAndStopsSelf() {
        val dispatcher = StandardTestDispatcher()
        val testScope = TestScope(dispatcher)
        ShortGraceService.dispatcherOverride = dispatcher

        var graceExpiredCalls = 0
        ShortGraceService.onGraceExpired = { graceExpiredCalls++ }

        val controller = Robolectric.buildService(ShortGraceService::class.java).create()
        val service = controller.get()
        service.onStartCommand(
            Intent().apply {
                putExtra(ShortGraceService.EXTRA_TITLE, "Grace")
                putExtra(ShortGraceService.EXTRA_BODY, "120s")
                putExtra(ShortGraceService.EXTRA_GRACE_CAP_MS, 120_000L)
            },
            0,
            7,
        )

        testScope.advanceTimeBy(119_999L)
        testScope.runCurrent()
        assertEquals(0, graceExpiredCalls)
        assertFalse(shadowOf(service).isStoppedBySelf)

        testScope.advanceTimeBy(1L)
        testScope.runCurrent()
        assertEquals(1, graceExpiredCalls)
        assertTrue(shadowOf(service).isStoppedBySelf)
        controller.destroy()
    }

    @Test
    fun onDestroyCancelsGraceCapCoroutine() {
        val dispatcher = StandardTestDispatcher()
        val testScope = TestScope(dispatcher)
        ShortGraceService.dispatcherOverride = dispatcher

        var graceExpiredCalls = 0
        ShortGraceService.onGraceExpired = { graceExpiredCalls++ }

        val controller = Robolectric.buildService(ShortGraceService::class.java).create()
        val service = controller.get()
        service.onStartCommand(Intent(), 0, 1)

        controller.destroy()
        testScope.advanceTimeBy(200_000L)
        testScope.runCurrent()
        assertEquals(0, graceExpiredCalls)
    }

    @Test
    fun startFromOnStopNeverStartsForegroundService() {
        val base = ApplicationProvider.getApplicationContext<Context>()
        val context = object : ContextWrapper(base) {
            override fun startForegroundService(service: Intent?): android.content.ComponentName? {
                error("Foreground service startup is disabled")
            }
        }
        assertFalse(ShortGraceService.startFromOnStop(context, "Title", "Body"))
        assertFalse(ShortGraceService.startFromOnStop(base, "Title", "Body"))
    }

    @Test
    fun api34SingleArgOnTimeoutStopsSelfBeforeCallbackAndDeduplicatesTwoArgCall() {
        var callbackCount = 0
        var stoppedBeforeCallback = false
        val controller = Robolectric.buildService(ShortGraceService::class.java).create()
        val service = controller.get()
        ShortGraceService.onOsTimeout = {
            callbackCount++
            stoppedBeforeCallback = shadowOf(service).isStoppedBySelf
        }
        service.onStartCommand(Intent(), 0, 5)

        @Suppress("DEPRECATION")
        service.onTimeout(5)
        service.onTimeout(5, ServiceInfo.FOREGROUND_SERVICE_TYPE_SHORT_SERVICE)

        assertEquals(1, callbackCount)
        assertTrue("stopSelf must be called BEFORE firing onOsTimeout", stoppedBeforeCallback)
        assertTrue(shadowOf(service).isStoppedBySelf)
        controller.destroy()
    }
}
