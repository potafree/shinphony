@file:OptIn(kotlinx.coroutines.ExperimentalCoroutinesApi::class)

package net.potafree.shinphony.core.git

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

private class VirtualHostMonitorClock {
    private val waiters = ArrayDeque<Pair<Long, CompletableDeferred<Unit>>>()
    val scheduledDelaysMs = mutableListOf<Long>()

    val clock = HostMonitorClock { millis ->
        scheduledDelaysMs += millis
        val deferred = CompletableDeferred<Unit>()
        waiters.addLast(millis to deferred)
        try {
            deferred.await()
        } finally {
            waiters.removeAll { it.second === deferred }
        }
    }

    val pendingCount: Int get() = waiters.size

    fun fireNext(): Long {
        val (ms, deferred) = waiters.removeFirst()
        deferred.complete(Unit)
        return ms
    }
}

class HostMonitorPollerTest {

    private fun fakeSnapshot(tick: Int): HostMonitorSnapshot = HostMonitorSnapshot(
        platform = HostMonitorPlatform.LINUX,
        hostname = "node-01",
        platformDescription = "Linux",
        cores = 8,
        uptimeSeconds = 1000.0 + tick * 3.0,
        load = HostMonitorLoad(1.0, 1.0, 1.0),
        cpuPercent = (tick * 10.0) % 100.0,
        memory = HostMonitorMemory(totalBytes = 1000L, usedBytes = (200L + tick * 10L).coerceAtMost(1000L)),
        network = HostMonitorNetwork(
            interfaceName = "eth0",
            rxBytesPerSecond = 1024.0 * tick,
            txBytesPerSecond = 512.0 * tick,
        ),
        disks = emptyList(),
        processes = emptyList(),
    )

    @Test
    fun `executes Tick 0 immediately Tick 1 after 1000ms then every 3000ms and bounds history to 30 samples`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val pollerScope = TestScope(dispatcher)
        val virtualClock = VirtualHostMonitorClock()
        var probes = 0

        val poller = HostMonitorPoller(
            collectSample = {
                probes += 1
                fakeSnapshot(probes)
            },
            scope = pollerScope,
            clock = virtualClock.clock,
            timing = HostMonitorTiming(firstDeltaDelayMs = 1_000L, intervalMs = 3_000L, idlePauseTicks = 200),
            maxSamples = 30,
        )

        // Idle before start -> 0 wakeups
        assertEquals(HostMonitorPollerState.Idle, poller.state.value.state)
        assertEquals(0, probes)
        assertEquals(0, virtualClock.scheduledDelaysMs.size)

        poller.start()
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Running, poller.state.value.state)
        assertEquals(1, probes)
        assertEquals(listOf(1_000L), virtualClock.scheduledDelaysMs)

        // Fire Tick 1 (+1000ms) -> next delay must be 3000ms
        virtualClock.fireNext()
        pollerScope.runCurrent()
        assertEquals(2, probes)
        assertEquals(listOf(1_000L, 3_000L), virtualClock.scheduledDelaysMs)

        // Run 35 more ticks and verify rolling history is strictly bounded to 30
        repeat(35) {
            virtualClock.fireNext()
            pollerScope.runCurrent()
        }
        assertEquals(37, probes)
        val history = poller.state.value.history
        assertEquals(30, history.cpuPercent.size)
        assertEquals(30, history.memoryPercent.size)
        assertEquals(30, history.netRxKiBPerSec.size)
        assertEquals(30, history.netTxKiBPerSec.size)

        poller.stop()
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Stopped, poller.state.value.state)
        assertEquals(0, virtualClock.pendingCount, "stop() must cancel pending clock wakeup immediately")
    }

    @Test
    fun `auto pauses after idlePauseTicks and resumes cleanly on resume()`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val pollerScope = TestScope(dispatcher)
        val virtualClock = VirtualHostMonitorClock()
        var probes = 0

        val poller = HostMonitorPoller(
            collectSample = {
                probes += 1
                fakeSnapshot(probes)
            },
            scope = pollerScope,
            clock = virtualClock.clock,
            timing = HostMonitorTiming(firstDeltaDelayMs = 1_000L, intervalMs = 3_000L, idlePauseTicks = 3),
        )

        poller.start()
        pollerScope.runCurrent()
        assertEquals(1, probes)

        virtualClock.fireNext()
        pollerScope.runCurrent()
        assertEquals(2, probes)

        virtualClock.fireNext()
        pollerScope.runCurrent()
        assertEquals(3, probes)
        assertEquals(
            HostMonitorPollerState.Paused(HostMonitorPauseReason.IDLE_TIMEOUT),
            poller.state.value.state,
        )
        assertEquals(0, virtualClock.pendingCount, "0 wakeups allowed after idle timeout")

        poller.resume()
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Running, poller.state.value.state)
        assertEquals(4, probes)
        poller.stop()
    }

    @Test
    fun `zero wakeups when hidden or backgrounded and never overlaps probes`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val pollerScope = TestScope(dispatcher)
        val virtualClock = VirtualHostMonitorClock()
        val probeGate = CompletableDeferred<Unit>()
        var activeProbes = 0
        var maxOverlap = 0
        var probes = 0

        val poller = HostMonitorPoller(
            collectSample = {
                probes += 1
                activeProbes += 1
                maxOverlap = maxOf(maxOverlap, activeProbes)
                try {
                    if (probes == 1) probeGate.await()
                    fakeSnapshot(probes)
                } finally {
                    activeProbes -= 1
                }
            },
            scope = pollerScope,
            clock = virtualClock.clock,
        )

        poller.start()
        pollerScope.runCurrent()
        assertEquals(1, probes)
        assertEquals(0, virtualClock.pendingCount, "sleep must NOT start before probe returns")

        probeGate.complete(Unit)
        pollerScope.runCurrent()
        assertEquals(1, maxOverlap)
        assertEquals(1, virtualClock.pendingCount)

        // Hide sheet -> synchronous cancel, 0 wakeups
        poller.onVisibilityChanged(false)
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Paused(HostMonitorPauseReason.HIDDEN), poller.state.value.state)
        assertEquals(0, virtualClock.pendingCount)
        val probesWhileHidden = probes

        // Visible again -> resumes
        poller.onVisibilityChanged(true)
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Running, poller.state.value.state)
        assertTrue(probes > probesWhileHidden)

        // Background lifecycle -> synchronous cancel, 0 wakeups
        poller.onLifecycleChanged(HostMonitorLifecyclePhase.BACKGROUND)
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Paused(HostMonitorPauseReason.LIFECYCLE), poller.state.value.state)
        assertEquals(0, virtualClock.pendingCount)

        // Back to active -> resumes silently
        poller.onLifecycleChanged(HostMonitorLifecyclePhase.ACTIVE)
        pollerScope.runCurrent()
        assertEquals(HostMonitorPollerState.Running, poller.state.value.state)

        poller.stop()
        pollerScope.runCurrent()
        assertEquals(0, virtualClock.pendingCount)
    }

    @Test
    fun `round2 p1f backs off exponentially on consecutive probe failures and resets on success`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val pollerScope = TestScope(dispatcher)
        val virtualClock = VirtualHostMonitorClock()
        var attempt = 0

        val poller = HostMonitorPoller(
            collectSample = {
                attempt += 1
                if (attempt <= 5) {
                    throw HostMonitorException.Transport("Transient SSH drop #$attempt")
                }
                fakeSnapshot(attempt)
            },
            scope = pollerScope,
            clock = virtualClock.clock,
            timing = HostMonitorTiming(firstDeltaDelayMs = 1_000L, intervalMs = 3_000L, idlePauseTicks = 200),
        )

        poller.start()
        pollerScope.runCurrent()
        repeat(5) {
            virtualClock.fireNext()
            pollerScope.runCurrent()
        }
        assertEquals(
            listOf(3_000L, 6_000L, 12_000L, 24_000L, 30_000L, 1_000L),
            virtualClock.scheduledDelaysMs,
            "Consecutive failures must back off 3s->6s->12s->24s->30s cap and reset on success",
        )
        poller.stop()
    }
}
