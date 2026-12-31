package net.potafree.shinphony.core.connect

import net.potafree.shinphony.kit.ManualClock
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class BackgroundGraceCoordinatorTest {

    @Test
    fun configChangeOnStopIsCompleteNoOp() {
        val clock = ManualClock(1_000L)
        var shedCount = 0
        var startCount = 0
        var disconnectCount = 0
        val coordinator = BackgroundGraceCoordinator(
            clock = clock,
            onShedImmediate = { shedCount++ },
            onStartGraceService = { startCount++; true },
            onDisconnectAll = { disconnectCount++ },
        )

        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = true)

        assertEquals(BackgroundGracePhase.FOREGROUND, coordinator.phase.value)
        assertNull(coordinator.graceStartedAtMs)
        assertEquals(0, shedCount)
        assertEquals(0, startCount)
        assertEquals(0, disconnectCount)
    }

    @Test
    fun onStopWithLiveSessionsShedsImmediatelyAndStartsGraceAndCancelsBefore120s() {
        val clock = ManualClock(10_000L)
        val events = mutableListOf<String>()
        val coordinator = BackgroundGraceCoordinator(
            clock = clock,
            onShedImmediate = { events.add("shed") },
            onStartGraceService = { cap -> events.add("start:$cap"); true },
            onStopGraceService = { events.add("stop") },
            onCaptureSnapshots = { events.add("snapshot") },
            onDisconnectAll = { events.add("disconnect") },
            onSilentReattach = { events.add("reattach") },
        )

        // t = 0: stop with live sessions
        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = false)
        assertEquals(BackgroundGracePhase.GRACE_ACTIVE, coordinator.phase.value)
        assertEquals(10_000L, coordinator.graceStartedAtMs)
        assertEquals(listOf("shed", "start:120000"), events)

        // t = 60 s: still within 120 s grace window
        clock.advanceBy(60_000L)
        assertFalse(coordinator.checkElapsedGrace())
        assertEquals(BackgroundGracePhase.GRACE_ACTIVE, coordinator.phase.value)

        // Return to foreground before 120 s: stops grace service, keeps live sessions, NO disconnect or reattach
        coordinator.onActivityStart()
        assertEquals(BackgroundGracePhase.FOREGROUND, coordinator.phase.value)
        assertNull(coordinator.graceStartedAtMs)
        assertEquals(listOf("shed", "start:120000", "stop"), events)
    }

    @Test
    fun graceExpiryAt120sSnapshotsDisconnectsAndSilentReattachesOnStart() {
        val clock = ManualClock(5_000L)
        val events = mutableListOf<String>()
        val coordinator = BackgroundGraceCoordinator(
            clock = clock,
            onShedImmediate = { events.add("shed") },
            onStartGraceService = { events.add("start"); true },
            onStopGraceService = { events.add("stop") },
            onCaptureSnapshots = { events.add("snapshot") },
            onDisconnectAll = { events.add("disconnect") },
            onSilentReattach = { events.add("reattach") },
        )

        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = false)
        clock.advanceBy(120_000L)
        assertTrue(coordinator.checkElapsedGrace())
        assertEquals(BackgroundGracePhase.DISCONNECTED, coordinator.phase.value)
        assertEquals(listOf("shed", "start", "snapshot", "disconnect", "stop"), events)

        // Duplicate OS timeout or grace timeout is idempotent
        coordinator.onGraceTimeout()
        coordinator.onServiceTimeout()
        assertEquals(listOf("shed", "start", "snapshot", "disconnect", "stop"), events)

        // Returning to foreground triggers silent reattach
        coordinator.onActivityStart()
        assertEquals(BackgroundGracePhase.FOREGROUND, coordinator.phase.value)
        assertEquals(listOf("shed", "start", "snapshot", "disconnect", "stop", "reattach"), events)
    }

    @Test
    fun serviceTimeoutEarlyFromAndroidOsTriggersSnapshotAndDisconnect() {
        val clock = ManualClock(0L)
        val events = mutableListOf<String>()
        val coordinator = BackgroundGraceCoordinator(
            clock = clock,
            onShedImmediate = { events.add("shed") },
            onStartGraceService = { events.add("start"); true },
            onStopGraceService = { events.add("stop") },
            onCaptureSnapshots = { events.add("snapshot") },
            onDisconnectAll = { events.add("disconnect") },
            onSilentReattach = { events.add("reattach") },
        )

        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = false)
        clock.advanceBy(45_000L)
        coordinator.onServiceTimeout()
        assertEquals(BackgroundGracePhase.DISCONNECTED, coordinator.phase.value)
        assertEquals(listOf("shed", "start", "snapshot", "disconnect", "stop"), events)
    }

    @Test
    fun onStopWithNoLiveSessionsShedsWithoutStartingGraceService() {
        val events = mutableListOf<String>()
        val coordinator = BackgroundGraceCoordinator(
            onShedImmediate = { events.add("shed") },
            onStartGraceService = { events.add("start"); true },
            onDisconnectAll = { events.add("disconnect") },
        )

        coordinator.onActivityStop(hasLiveSessions = false, isChangingConfigurations = false)
        assertEquals(BackgroundGracePhase.FOREGROUND, coordinator.phase.value)
        assertEquals(listOf("shed"), events)
    }

    @Test
    fun fgsStartRejectedFallsBackToImmediateSnapshotAndDisconnect() {
        val events = mutableListOf<String>()
        val coordinator = BackgroundGraceCoordinator(
            onShedImmediate = { events.add("shed") },
            onStartGraceService = { events.add("start-denied"); false },
            onStopGraceService = { events.add("stop") },
            onCaptureSnapshots = { events.add("snapshot") },
            onDisconnectAll = { events.add("disconnect") },
            onSilentReattach = { events.add("reattach") },
        )

        coordinator.onActivityStop(hasLiveSessions = true, isChangingConfigurations = false)
        assertEquals(BackgroundGracePhase.DISCONNECTED, coordinator.phase.value)
        assertEquals(listOf("shed", "start-denied", "snapshot", "disconnect"), events)
    }
}
