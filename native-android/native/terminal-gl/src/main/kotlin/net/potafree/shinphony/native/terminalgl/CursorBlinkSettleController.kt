package net.potafree.shinphony.native.terminalgl

import net.potafree.shinphony.kit.AppClock

/**
 * Pure-Kotlin state machine implementing the #979 D2 15-second cursor-blink settle policy.
 *
 * When idle beyond [settleTimeoutMs], or when [powerSaveMode] is active, or when the surface is
 * paused/invisible, or when [blinkEnabled] is false, [nextBlinkDelayMs] returns `null` so zero
 * choreographer wakeups or GPU draws are scheduled and the cursor stays steady-on.
 */
class CursorBlinkSettleController(
    private val clock: AppClock = AppClock.System,
    var settleTimeoutMs: Long = DEFAULT_SETTLE_TIMEOUT_MS,
    val blinkHalfPeriodMs: Long = DEFAULT_BLINK_HALF_PERIOD_MS,
) {
    init {
        require(settleTimeoutMs >= 0L) { "settleTimeoutMs must be >= 0" }
        require(blinkHalfPeriodMs > 0L) { "blinkHalfPeriodMs must be > 0" }
    }

    var blinkEnabled: Boolean = true
    var powerSaveMode: Boolean = false
    var visibleAndResumed: Boolean = true
    var cursorVisibleFromTerminal: Boolean = true

    private var lastActivityMs: Long = clock.nowMillis()

    fun onActivity() {
        lastActivityMs = clock.nowMillis()
    }

    fun isCursorDrawn(): Boolean {
        if (!cursorVisibleFromTerminal) return false
        if (!blinkEnabled || powerSaveMode || settleTimeoutMs <= 0L) return true
        val elapsed = (clock.nowMillis() - lastActivityMs).coerceAtLeast(0L)
        if (elapsed >= settleTimeoutMs) return true
        val halfPeriods = elapsed / blinkHalfPeriodMs
        return (halfPeriods % 2L) == 0L
    }

    fun shouldScheduleNextBlink(): Boolean = nextBlinkDelayMs() != null

    fun nextBlinkDelayMs(): Long? {
        if (!visibleAndResumed || !cursorVisibleFromTerminal || !blinkEnabled || powerSaveMode) {
            return null
        }
        if (settleTimeoutMs <= 0L) {
            return null
        }
        val elapsed = (clock.nowMillis() - lastActivityMs).coerceAtLeast(0L)
        if (elapsed >= settleTimeoutMs) {
            return null
        }
        val remainingInHalf = blinkHalfPeriodMs - (elapsed % blinkHalfPeriodMs)
        val remainingToSettle = settleTimeoutMs - elapsed
        return minOf(remainingInHalf, remainingToSettle).coerceAtLeast(1L)
    }

    companion object {
        const val DEFAULT_SETTLE_TIMEOUT_MS: Long = 15_000L
        const val DEFAULT_BLINK_HALF_PERIOD_MS: Long = 530L
    }
}
