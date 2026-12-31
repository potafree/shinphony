package net.potafree.shinphony.core.connect

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import net.potafree.shinphony.kit.AppClock

enum class BackgroundGracePhase {
    FOREGROUND,
    GRACE_ACTIVE,
    DISCONNECTED,
}

class BackgroundGraceCoordinator(
    private val clock: AppClock = AppClock.System,
    val graceCapMs: Long = DEFAULT_GRACE_CAP_MS,
    private val onShedImmediate: () -> Unit = {},
    private val onStartGraceService: (Long) -> Boolean = { true },
    private val onStopGraceService: () -> Unit = {},
    private val onCaptureSnapshots: () -> Unit = {},
    private val onDisconnectAll: () -> Unit = {},
    private val onSilentReattach: () -> Unit = {},
) {
    private val lock = Any()
    private val _phase = MutableStateFlow(BackgroundGracePhase.FOREGROUND)
    val phase: StateFlow<BackgroundGracePhase> = _phase.asStateFlow()

    @Volatile
    var graceStartedAtMs: Long? = null
        private set

    fun onActivityStop(hasLiveSessions: Boolean, isChangingConfigurations: Boolean) {
        if (isChangingConfigurations) return

        onShedImmediate()
        if (!hasLiveSessions) {
            synchronized(lock) {
                graceStartedAtMs = null
                _phase.value = BackgroundGracePhase.FOREGROUND
            }
            return
        }

        val now = clock.nowMillis()
        synchronized(lock) {
            graceStartedAtMs = now
            _phase.value = BackgroundGracePhase.GRACE_ACTIVE
        }

        val started = onStartGraceService(graceCapMs)
        if (!started) {
            synchronized(lock) {
                if (_phase.value != BackgroundGracePhase.GRACE_ACTIVE) return
                graceStartedAtMs = null
                _phase.value = BackgroundGracePhase.DISCONNECTED
            }
            onCaptureSnapshots()
            onDisconnectAll()
        }
    }

    fun onGraceTimeout() {
        expireGraceIfActive()
    }

    fun onServiceTimeout() {
        expireGraceIfActive()
    }

    fun checkElapsedGrace(): Boolean {
        val shouldExpire = synchronized(lock) {
            val start = graceStartedAtMs
            _phase.value == BackgroundGracePhase.GRACE_ACTIVE &&
                start != null &&
                (clock.nowMillis() - start) >= graceCapMs
        }
        if (shouldExpire) {
            expireGraceIfActive()
        }
        return shouldExpire
    }

    fun onActivityStart() {
        val prev = synchronized(lock) {
            val current = _phase.value
            graceStartedAtMs = null
            _phase.value = BackgroundGracePhase.FOREGROUND
            current
        }
        when (prev) {
            BackgroundGracePhase.GRACE_ACTIVE -> onStopGraceService()
            BackgroundGracePhase.DISCONNECTED -> onSilentReattach()
            BackgroundGracePhase.FOREGROUND -> Unit
        }
    }

    private fun expireGraceIfActive() {
        val transition = synchronized(lock) {
            if (_phase.value != BackgroundGracePhase.GRACE_ACTIVE) {
                false
            } else {
                graceStartedAtMs = null
                _phase.value = BackgroundGracePhase.DISCONNECTED
                true
            }
        }
        if (!transition) return
        onCaptureSnapshots()
        onDisconnectAll()
        onStopGraceService()
    }

    companion object {
        const val DEFAULT_GRACE_CAP_MS: Long = 120_000L
    }
}
