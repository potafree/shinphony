package net.potafree.shinphony.feature.filesgit

import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.EmptyCoroutineContext
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.git.HostMonitorClock
import net.potafree.shinphony.core.git.HostMonitorCollector
import net.potafree.shinphony.core.git.HostMonitorHistory
import net.potafree.shinphony.core.git.HostMonitorLifecyclePhase
import net.potafree.shinphony.core.git.HostMonitorPoller
import net.potafree.shinphony.core.git.HostMonitorPollerState
import net.potafree.shinphony.core.git.HostMonitorProcess
import net.potafree.shinphony.core.git.HostMonitorProcessSort
import net.potafree.shinphony.core.git.HostMonitorSnapshot
import net.potafree.shinphony.core.git.HostMonitorTiming
import net.potafree.shinphony.core.git.SystemHostMonitorClock

data class HostMonitorUiState(
    val snapshot: HostMonitorSnapshot? = null,
    val history: HostMonitorHistory = HostMonitorHistory(),
    val pollerState: HostMonitorPollerState = HostMonitorPollerState.Idle,
    val processSort: HostMonitorProcessSort = HostMonitorProcessSort.CPU,
    val isLoading: Boolean = false,
    val isKilling: Boolean = false,
    val errorMessage: String? = null,
    val pendingKillProcess: HostMonitorProcess? = null,
) {
    val displayedProcesses: List<HostMonitorProcess>
        get() = snapshot?.topProcesses(processSort, limit = DEFAULT_PROCESS_LIMIT).orEmpty()

    companion object {
        const val DEFAULT_PROCESS_LIMIT: Int = 8
    }
}

/**
 * Host Monitor controller supporting both explicit on-demand [refresh] and user-approved
 * foreground-only live polling (`PL-A02`) via [HostMonitorPoller]. Constructing the controller
 * performs zero execs and zero wakeups until [refresh] or [startLive] is invoked.
 */
class HostMonitorController(
    private val collector: HostMonitorCollector,
    private val onKillProcess: (suspend (Int) -> Unit)? = null,
) {
    private val _state = MutableStateFlow(HostMonitorUiState())
    val state: StateFlow<HostMonitorUiState> = _state.asStateFlow()

    private var poller: HostMonitorPoller? = null
    private var observerJob: Job? = null

    fun updateStateForPreview(transform: (HostMonitorUiState) -> HostMonitorUiState) {
        _state.update(transform)
    }

    fun startLive(
        scope: CoroutineScope,
        clock: HostMonitorClock = SystemHostMonitorClock,
        timing: HostMonitorTiming = HostMonitorTiming.Standard,
        initialLifecycle: HostMonitorLifecyclePhase = HostMonitorLifecyclePhase.ACTIVE,
        probeContext: CoroutineContext = EmptyCoroutineContext,
    ) {
        stopLive()
        val instance = HostMonitorPoller(
            collector = collector,
            scope = scope,
            clock = clock,
            timing = timing,
            probeContext = probeContext,
        )
        poller = instance
        instance.onLifecycleChanged(initialLifecycle)
        observerJob = scope.launch {
            instance.state.collect { polled ->
                _state.update { prev ->
                    prev.copy(
                        snapshot = polled.snapshot ?: prev.snapshot,
                        history = if (polled.history.sampleCount > 0) polled.history else prev.history,
                        pollerState = polled.state,
                        errorMessage = polled.lastError?.let { it.message ?: it.javaClass.simpleName }
                            ?: if (polled.snapshot != null) null else prev.errorMessage,
                    )
                }
            }
        }
        instance.start()
    }

    fun stopLive() {
        poller?.stop()
        poller = null
        observerJob?.cancel()
        observerJob = null
    }

    fun resumeLive() {
        poller?.resume()
    }

    fun noteInteraction() {
        poller?.noteInteraction()
    }

    fun onVisibilityChanged(visible: Boolean) {
        poller?.onVisibilityChanged(visible)
    }

    fun onLifecycleChanged(phase: HostMonitorLifecyclePhase) {
        poller?.onLifecycleChanged(phase)
    }

    suspend fun refresh() {
        poller?.noteInteraction()
        _state.update { it.copy(isLoading = true, errorMessage = null) }
        try {
            val snap = collector.refresh()
            _state.update {
                it.copy(
                    snapshot = snap,
                    history = it.history.append(snap),
                    isLoading = false,
                    errorMessage = null,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isLoading = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    isLoading = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun setProcessSort(sort: HostMonitorProcessSort) {
        poller?.noteInteraction()
        _state.update { it.copy(processSort = sort) }
    }

    fun requestKillProcess(process: HostMonitorProcess) {
        poller?.noteInteraction()
        _state.update { it.copy(pendingKillProcess = process, errorMessage = null) }
    }

    fun cancelKillProcess() {
        poller?.noteInteraction()
        _state.update { it.copy(pendingKillProcess = null) }
    }

    suspend fun confirmKillProcess() {
        poller?.noteInteraction()
        val target = _state.value.pendingKillProcess ?: return
        val killer = onKillProcess
        if (killer == null) {
            _state.update { it.copy(pendingKillProcess = null) }
            return
        }
        _state.update { it.copy(isKilling = true, errorMessage = null) }
        try {
            killer(target.pid)
            _state.update {
                it.copy(
                    pendingKillProcess = null,
                    isKilling = false,
                )
            }
        } catch (e: CancellationException) {
            _state.update { it.copy(isKilling = false) }
            throw e
        } catch (e: Throwable) {
            _state.update {
                it.copy(
                    pendingKillProcess = null,
                    isKilling = false,
                    errorMessage = e.message ?: e.javaClass.simpleName,
                )
            }
        }
    }

    fun clearError() {
        _state.update { it.copy(errorMessage = null) }
    }
}
