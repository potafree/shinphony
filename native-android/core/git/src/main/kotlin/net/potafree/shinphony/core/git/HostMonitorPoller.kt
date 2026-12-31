package net.potafree.shinphony.core.git

import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/**
 * The poller's only notion of time, so unit tests can drive exact wakeups via a virtual clock.
 */
fun interface HostMonitorClock {
    suspend fun delay(millis: Long)
}

object SystemHostMonitorClock : HostMonitorClock {
    override suspend fun delay(millis: Long) {
        kotlinx.coroutines.delay(millis.coerceAtLeast(0L))
    }
}

data class HostMonitorTiming(
    val firstDeltaDelayMs: Long = 1_000L,
    val intervalMs: Long = 3_000L,
    val tickTimeoutMs: Long = 10_000L,
    val idlePauseTicks: Int = 200,
    val maxBackoffMs: Long = 30_000L,
) {
    companion object {
        val Standard = HostMonitorTiming()
    }
}

enum class HostMonitorPauseReason {
    IDLE_TIMEOUT,
    LIFECYCLE,
    HIDDEN,
}

enum class HostMonitorLifecyclePhase {
    ACTIVE,
    PAUSED,
    BACKGROUND,
}

sealed interface HostMonitorPollerState {
    data object Idle : HostMonitorPollerState
    data object Running : HostMonitorPollerState
    data class Paused(val reason: HostMonitorPauseReason) : HostMonitorPollerState
    data object Stopped : HostMonitorPollerState
}

/**
 * Bounded rolling telemetry history (default max 30 samples) used by Host Monitor sparklines.
 */
data class HostMonitorHistory(
    val cpuPercent: List<Double> = emptyList(),
    val memoryPercent: List<Double> = emptyList(),
    val netRxKiBPerSec: List<Double> = emptyList(),
    val netTxKiBPerSec: List<Double> = emptyList(),
) {
    val sampleCount: Int
        get() = maxOf(cpuPercent.size, memoryPercent.size, netRxKiBPerSec.size, netTxKiBPerSec.size)

    fun append(snapshot: HostMonitorSnapshot, maxSamples: Int = DEFAULT_MAX_SAMPLES): HostMonitorHistory {
        val cap = maxSamples.coerceAtLeast(1)
        val nextCpu = snapshot.cpuPercent?.let { appendBounded(cpuPercent, it.coerceIn(0.0, 100.0), cap) } ?: cpuPercent
        val nextMem = snapshot.memory?.let { appendBounded(memoryPercent, (it.usedFraction * 100.0).coerceIn(0.0, 100.0), cap) }
            ?: memoryPercent
        val nextRx = snapshot.network.rxBytesPerSecond
            ?.takeIf { it.isFinite() && it >= 0.0 }
            ?.let { appendBounded(netRxKiBPerSec, it / 1024.0, cap) }
            ?: netRxKiBPerSec
        val nextTx = snapshot.network.txBytesPerSecond
            ?.takeIf { it.isFinite() && it >= 0.0 }
            ?.let { appendBounded(netTxKiBPerSec, it / 1024.0, cap) }
            ?: netTxKiBPerSec
        return HostMonitorHistory(
            cpuPercent = nextCpu,
            memoryPercent = nextMem,
            netRxKiBPerSec = nextRx,
            netTxKiBPerSec = nextTx,
        )
    }

    companion object {
        const val DEFAULT_MAX_SAMPLES: Int = 30

        private fun appendBounded(list: List<Double>, value: Double, cap: Int): List<Double> {
            val combined = if (list.size >= cap) {
                list.subList(list.size - cap + 1, list.size) + value
            } else {
                list + value
            }
            return combined
        }
    }
}

data class HostMonitorPollerSnapshot(
    val state: HostMonitorPollerState = HostMonitorPollerState.Idle,
    val snapshot: HostMonitorSnapshot? = null,
    val history: HostMonitorHistory = HostMonitorHistory(),
    val lastError: Throwable? = null,
    val completedTicks: Int = 0,
)

/**
 * User-approved foreground-only live Host Monitor poller (PL-A02; 1:1 port of iOS `HostMonitorPoller`).
 * - Tick 0 executes immediately on [start].
 * - Tick 1 runs after [HostMonitorTiming.firstDeltaDelayMs] (1000 ms) for the first exact delta.
 * - Subsequent ticks run [HostMonitorTiming.intervalMs] (3000 ms) AFTER the previous probe returns
 *   (probes never overlap).
 * - Auto-pauses after [HostMonitorTiming.idlePauseTicks] (200 ticks, ~10 min) without [noteInteraction].
 * - [stop], [onVisibilityChanged] (`false`), and [onLifecycleChanged] (non-`ACTIVE`) cancel the
 *   loop synchronously -> 0 wakeups when hidden, backgrounded, or dismissed.
 */
class HostMonitorPoller(
    private val collectSample: suspend () -> HostMonitorSnapshot,
    private val scope: CoroutineScope,
    private val clock: HostMonitorClock = SystemHostMonitorClock,
    private val timing: HostMonitorTiming = HostMonitorTiming.Standard,
    private val maxSamples: Int = HostMonitorHistory.DEFAULT_MAX_SAMPLES,
    private val probeContext: CoroutineContext = EmptyCoroutineContext,
) {
    constructor(
        collector: HostMonitorCollector,
        scope: CoroutineScope,
        clock: HostMonitorClock = SystemHostMonitorClock,
        timing: HostMonitorTiming = HostMonitorTiming.Standard,
        maxSamples: Int = HostMonitorHistory.DEFAULT_MAX_SAMPLES,
        probeContext: CoroutineContext = EmptyCoroutineContext,
    ) : this(
        collectSample = { collector.refresh() },
        scope = scope,
        clock = clock,
        timing = timing,
        maxSamples = maxSamples,
        probeContext = probeContext,
    )

    private val _state = MutableStateFlow(HostMonitorPollerSnapshot())
    val state: StateFlow<HostMonitorPollerSnapshot> = _state.asStateFlow()

    private var lifecycle: HostMonitorLifecyclePhase = HostMonitorLifecyclePhase.ACTIVE
    private var visible: Boolean = true
    private var generation: Long = 0L
    private var ticksSinceInteraction: Int = 0
    private var successfulTicks: Int = 0
    private var consecutiveFailures: Int = 0
    private var loopJob: Job? = null

    val isRunning: Boolean
        get() = _state.value.state == HostMonitorPollerState.Running

    fun start() {
        if (!visible) {
            _state.update { it.copy(state = HostMonitorPollerState.Paused(HostMonitorPauseReason.HIDDEN)) }
            return
        }
        if (lifecycle != HostMonitorLifecyclePhase.ACTIVE) {
            _state.update { it.copy(state = HostMonitorPollerState.Paused(HostMonitorPauseReason.LIFECYCLE)) }
            return
        }
        if (_state.value.state == HostMonitorPollerState.Running) return
        beginLoop()
    }

    fun stop() {
        haltLoop()
        _state.update { it.copy(state = HostMonitorPollerState.Stopped) }
    }

    fun resume() {
        if (_state.value.state == HostMonitorPollerState.Running) return
        start()
    }

    fun noteInteraction() {
        ticksSinceInteraction = 0
    }

    fun onVisibilityChanged(isVisible: Boolean) {
        val wasVisible = visible
        visible = isVisible
        if (!isVisible) {
            if (_state.value.state == HostMonitorPollerState.Running) {
                haltLoop()
                _state.update { it.copy(state = HostMonitorPollerState.Paused(HostMonitorPauseReason.HIDDEN)) }
            }
        } else if (!wasVisible &&
            _state.value.state == HostMonitorPollerState.Paused(HostMonitorPauseReason.HIDDEN) &&
            lifecycle == HostMonitorLifecyclePhase.ACTIVE
        ) {
            beginLoop()
        }
    }

    fun onLifecycleChanged(phase: HostMonitorLifecyclePhase) {
        val previous = lifecycle
        lifecycle = phase
        if (phase != HostMonitorLifecyclePhase.ACTIVE) {
            if (_state.value.state == HostMonitorPollerState.Running) {
                haltLoop()
                _state.update { it.copy(state = HostMonitorPollerState.Paused(HostMonitorPauseReason.LIFECYCLE)) }
            }
        } else if (previous != HostMonitorLifecyclePhase.ACTIVE &&
            _state.value.state == HostMonitorPollerState.Paused(HostMonitorPauseReason.LIFECYCLE) &&
            visible
        ) {
            beginLoop()
        }
    }

    private fun beginLoop() {
        haltLoop()
        ticksSinceInteraction = 0
        successfulTicks = 0
        consecutiveFailures = 0
        val currentGen = generation
        _state.update { it.copy(state = HostMonitorPollerState.Running) }
        // Power ledger PL-A02: user-approved foreground-only live telemetry loop.
        loopJob = scope.launch {
            while (isActive) {
                val nextDelayMs = executeTick(currentGen) ?: break
                clock.delay(nextDelayMs)
            }
        }
    }

    private fun haltLoop() {
        generation += 1L
        loopJob?.cancel()
        loopJob = null
    }

    private suspend fun executeTick(currentGen: Long): Long? {
        if (currentGen != generation || _state.value.state != HostMonitorPollerState.Running) {
            return null
        }
        val collected = try {
            val sample = if (probeContext === EmptyCoroutineContext) {
                withTimeout(timing.tickTimeoutMs) { collectSample() }
            } else {
                withContext(probeContext) {
                    withTimeout(timing.tickTimeoutMs) { collectSample() }
                }
            }
            Result.success(sample)
        } catch (t: TimeoutCancellationException) {
            Result.failure(t)
        } catch (e: CancellationException) {
            throw e
        } catch (t: Throwable) {
            Result.failure(t)
        }
        if (currentGen != generation || _state.value.state != HostMonitorPollerState.Running) {
            return null
        }

        ticksSinceInteraction += 1
        val nextDelayMs = if (collected.isSuccess) {
            consecutiveFailures = 0
            successfulTicks += 1
            if (successfulTicks == 1) timing.firstDeltaDelayMs else timing.intervalMs
        } else {
            consecutiveFailures += 1
            val shift = (consecutiveFailures - 1).coerceAtMost(4)
            val backedOff = timing.intervalMs * (1L shl shift)
            backedOff.coerceAtMost(timing.maxBackoffMs.coerceAtLeast(timing.intervalMs))
        }
        val reachedIdleLimit = ticksSinceInteraction >= timing.idlePauseTicks

        _state.update { prev ->
            val nextSnapshot = collected.getOrNull() ?: prev.snapshot
            val nextHistory = collected.getOrNull()?.let { prev.history.append(it, maxSamples) } ?: prev.history
            prev.copy(
                snapshot = nextSnapshot,
                history = nextHistory,
                lastError = collected.exceptionOrNull(),
                completedTicks = prev.completedTicks + 1,
                state = if (reachedIdleLimit) {
                    HostMonitorPollerState.Paused(HostMonitorPauseReason.IDLE_TIMEOUT)
                } else {
                    prev.state
                },
            )
        }
        if (reachedIdleLimit) {
            haltLoop()
            return null
        }
        return nextDelayMs
    }
}
