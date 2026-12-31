package net.potafree.shinphony.feature.terminal.input

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction

/**
 * Event-driven press-and-hold key repeat controller for repeatable KeyBar keys.
 * Uses a single bounded pointer-scoped coroutine with immediate cancellation on
 * pointer UP/CANCEL/detach — zero repeating timers or unbounded loops.
 */
class KeyRepeater(
    val initialDelayMs: Long = INITIAL_DELAY_MS,
    val repeatIntervalMs: Long = REPEAT_INTERVAL_MS,
    val maxRepeatSteps: Int = MAX_REPEAT_STEPS,
) {
    private var activeJob: Job? = null

    val isRepeating: Boolean
        get() = activeJob?.isActive == true

    fun startHold(scope: CoroutineScope, onFire: () -> Unit): Job {
        release()
        onFire()
        lateinit var launched: Job
        launched = scope.launch {
            try {
                repeatAfterInitialDelay(onFire)
            } finally {
                if (activeJob === launched) {
                    activeJob = null
                }
            }
        }
        activeJob = launched
        return launched
    }

    suspend fun repeatAfterInitialDelay(onFire: () -> Unit) {
        delay(initialDelayMs)
        for (step in 0 until maxRepeatSteps) {
            onFire()
            if (step + 1 < maxRepeatSteps) {
                delay(repeatIntervalMs)
            }
        }
    }

    fun release() {
        val job = activeJob
        activeJob = null
        job?.cancel()
    }

    fun cancel() = release()

    companion object {
        const val INITIAL_DELAY_MS: Long = 380L
        const val REPEAT_INTERVAL_MS: Long = 55L
        const val MAX_REPEAT_STEPS: Int = 400

        val REPEATABLE_ACTIONS: Set<TerminalAccessoryAction> = setOf(
            TerminalAccessoryAction.ARROW_LEFT,
            TerminalAccessoryAction.ARROW_RIGHT,
            TerminalAccessoryAction.ARROW_UP,
            TerminalAccessoryAction.ARROW_DOWN,
            TerminalAccessoryAction.BACKSPACE,
            TerminalAccessoryAction.TAB,
        )

        fun isRepeatable(action: TerminalAccessoryAction): Boolean = action in REPEATABLE_ACTIONS
    }
}
