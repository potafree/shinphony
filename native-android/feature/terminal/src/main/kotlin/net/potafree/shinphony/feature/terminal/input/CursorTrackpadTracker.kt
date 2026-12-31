package net.potafree.shinphony.feature.terminal.input

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * Discrete cursor arrow steps produced by the spacebar/trackpad drag gesture.
 * `h > 0` is right; `v > 0` is up (previous line).
 */
data class CursorSteps(
    val h: Int,
    val v: Int,
) {
    companion object {
        val ZERO: CursorSteps = CursorSteps(h = 0, v = 0)
    }
}

/**
 * Pure gesture math translating 2D spacebar-trackpad drag deltas into discrete cursor
 * arrow steps with sub-cell remainder accumulation, deadzone, cross-axis wobble suppression,
 * and 2x vertical-dominance gating on the primary screen. Zero timers or allocations.
 */
class CursorTrackpadTracker(
    private val deadzonePx: Float = DEFAULT_DEADZONE_PX,
    private val onStepHaptic: (() -> Unit)? = null,
) {
    private var hasOrigin: Boolean = false
    private var originX: Double = 0.0
    private var originY: Double = 0.0
    private var lastX: Double = 0.0
    private var lastY: Double = 0.0
    private var remainderX: Double = 0.0
    private var remainderY: Double = 0.0
    private var directionX: Int = 0
    private var directionY: Int = 0
    private var maxNetDx: Double = 0.0
    private var verticalUnlocked: Boolean = false
    private var passedDeadzone: Boolean = false

    fun begin(xPx: Float, yPx: Float) {
        if (!xPx.isFinite() || !yPx.isFinite()) {
            reset()
            return
        }
        hasOrigin = true
        originX = xPx.toDouble()
        originY = yPx.toDouble()
        lastX = originX
        lastY = originY
        remainderX = 0.0
        remainderY = 0.0
        directionX = 0
        directionY = 0
        maxNetDx = 0.0
        verticalUnlocked = false
        passedDeadzone = deadzonePx <= 0f
    }

    fun reset() {
        hasOrigin = false
        originX = 0.0
        originY = 0.0
        lastX = 0.0
        lastY = 0.0
        remainderX = 0.0
        remainderY = 0.0
        directionX = 0
        directionY = 0
        maxNetDx = 0.0
        verticalUnlocked = false
        passedDeadzone = false
    }

    fun update(
        xPx: Float,
        yPx: Float,
        cellWidthPx: Float,
        cellHeightPx: Float,
        requireVerticalDominance: Boolean = true,
    ): CursorSteps {
        if (!hasOrigin || !xPx.isFinite() || !yPx.isFinite() ||
            !cellWidthPx.isFinite() || !cellHeightPx.isFinite() ||
            cellWidthPx <= 0f || cellHeightPx <= 0f
        ) {
            return CursorSteps.ZERO
        }
        val x = xPx.toDouble()
        val y = yPx.toDouble()
        val hStep = cellWidthPx.toDouble()
        val vStep = cellHeightPx.toDouble()

        val netDx = x - originX
        val netDy = y - originY
        if (!passedDeadzone) {
            if (hypot(netDx, netDy) < deadzonePx.toDouble()) {
                return CursorSteps.ZERO
            }
            passedDeadzone = true
        }

        maxNetDx = max(maxNetDx, abs(netDx))
        if (!verticalUnlocked && abs(netDy) >= vStep && abs(netDy) >= VERTICAL_DOMINANCE_RATIO * maxNetDx) {
            verticalUnlocked = true
        }

        var dx = x - lastX
        // Screen y grows downward; positive vertical step means Up.
        var dy = -(y - lastY)
        lastX = x
        lastY = y

        if (abs(netDx) >= VERTICAL_DOMINANCE_RATIO * abs(netDy) && abs(dy) < WOBBLE_FRACTION * vStep) {
            dy = 0.0
        }
        if (abs(netDy) >= VERTICAL_DOMINANCE_RATIO * abs(netDx) && abs(dx) < WOBBLE_FRACTION * hStep) {
            dx = 0.0
        }

        val verticalEnabled = !requireVerticalDominance || verticalUnlocked
        if (!verticalEnabled) {
            dy = 0.0
        }

        if (dx != 0.0) {
            val sign = if (dx > 0.0) 1 else -1
            if (directionX != 0 && sign != directionX) remainderX = 0.0
            directionX = sign
        }
        if (dy != 0.0) {
            val sign = if (dy > 0.0) 1 else -1
            if (directionY != 0 && sign != directionY) remainderY = 0.0
            directionY = sign
        }

        remainderX += dx
        remainderY += dy

        var h = discretize(remainderX, hStep)
        var v = if (verticalEnabled) discretize(remainderY, vStep) else 0

        if (abs(h) > MAX_STEPS_PER_UPDATE) {
            h = if (h > 0) MAX_STEPS_PER_UPDATE else -MAX_STEPS_PER_UPDATE
            remainderX = 0.0
        } else {
            remainderX -= h * hStep
        }

        if (abs(v) > MAX_STEPS_PER_UPDATE) {
            v = if (v > 0) MAX_STEPS_PER_UPDATE else -MAX_STEPS_PER_UPDATE
            remainderY = 0.0
        } else {
            remainderY -= v * vStep
        }

        if (h != 0) remainderY = 0.0
        if (v != 0) remainderX = 0.0

        val result = CursorSteps(h = h, v = v)
        if (h != 0 || v != 0) {
            onStepHaptic?.invoke()
        }
        return result
    }

    private fun discretize(remainder: Double, step: Double): Int {
        val value = (remainder + if (remainder >= 0.0) 1e-9 else -1e-9) / step
        if (!value.isFinite()) return 0
        val magnitude = min(abs(value), 1e15)
        return (if (value < 0.0) -magnitude else magnitude).toInt()
    }

    companion object {
        const val MAX_STEPS_PER_UPDATE: Int = 8
        const val VERTICAL_DOMINANCE_RATIO: Double = 2.0
        const val DEFAULT_DEADZONE_PX: Float = 4f
        private const val WOBBLE_FRACTION: Double = 0.5

        fun encodeSteps(steps: CursorSteps, applicationCursor: Boolean = false): String {
            if (steps.h == 0 && steps.v == 0) return ""
            val sb = StringBuilder()
            if (steps.h != 0) {
                val token = when {
                    steps.h > 0 && applicationCursor -> "\u001bOC"
                    steps.h > 0 -> "\u001b[C"
                    applicationCursor -> "\u001bOD"
                    else -> "\u001b[D"
                }
                sb.append(token.repeat(abs(steps.h)))
            }
            if (steps.v != 0) {
                val token = when {
                    steps.v > 0 && applicationCursor -> "\u001bOA"
                    steps.v > 0 -> "\u001b[A"
                    applicationCursor -> "\u001bOB"
                    else -> "\u001b[B"
                }
                sb.append(token.repeat(abs(steps.v)))
            }
            return sb.toString()
        }
    }
}
