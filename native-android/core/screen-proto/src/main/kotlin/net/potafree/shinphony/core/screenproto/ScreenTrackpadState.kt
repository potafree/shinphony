package net.potafree.shinphony.core.screenproto

import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.truncate

/**
 * RFB / Engine C pointer button bitmask values.
 */
object ScreenPointerButtons {
    const val NONE: Int = 0
    const val LEFT: Int = 1
    const val MIDDLE: Int = 2
    const val RIGHT: Int = 4
}

enum class ScreenInputMode(val rawValue: String) {
    DIRECT_TOUCH("direct"),
    TRACKPAD("trackpad"),
    ;

    companion object {
        fun fromRaw(raw: String?): ScreenInputMode =
            entries.firstOrNull { it.rawValue == raw?.trim() } ?: TRACKPAD
    }
}

enum class ScreenPointerSize(val scale: Float) {
    SMALL(1.0f),
    MEDIUM(1.5f),
    LARGE(2.0f),
}

/**
 * Relative virtual trackpad cursor with velocity-based acceleration, button/drag state,
 * tap/two-finger-tap synthesis, and sub-step scroll accumulation.
 */
class ScreenTrackpadState(
    width: Int,
    height: Int,
    var speed: Float = 1.0f,
    var accelerationEnabled: Boolean = true,
) {
    var width: Int = maxOf(1, width)
        private set
    var height: Int = maxOf(1, height)
        private set

    private var rawX: Float = minOf((this.width - 1).toFloat(), this.width / 2f)
    private var rawY: Float = minOf((this.height - 1).toFloat(), this.height / 2f)
    private var scrollX: Float = 0f
    private var scrollY: Float = 0f

    var buttonsMask: Int = ScreenPointerButtons.NONE
        private set

    val isDragging: Boolean get() = buttonsMask != ScreenPointerButtons.NONE

    val x: Int get() = rawX.roundToInt().coerceIn(0, width - 1)
    val y: Int get() = rawY.roundToInt().coerceIn(0, height - 1)

    fun applyDelta(dx: Float, dy: Float, dtMs: Long = 16L, gain: Float = 1.0f): ScreenPixelPoint {
        val accel = if (accelerationEnabled) {
            val safeDtMs = maxOf(1L, dtMs)
            val velocityPxPerSec = hypot(dx.toDouble(), dy.toDouble()).toFloat() * 1000f / safeDtMs
            1f + ((velocityPxPerSec - ACCEL_KNEE_PX_PER_SEC).coerceAtLeast(0f) / ACCEL_SLOPE)
                .coerceAtMost(MAX_ACCEL_BONUS)
        } else {
            1f
        }
        val maxX = (width - 1).toFloat()
        val maxY = (height - 1).toFloat()
        rawX = (rawX + dx * speed * gain * accel).coerceIn(0f, maxX)
        rawY = (rawY + dy * speed * gain * accel).coerceIn(0f, maxY)
        return ScreenPixelPoint(x, y)
    }

    fun moveTo(fx: Float, fy: Float): ScreenPixelPoint {
        rawX = fx.coerceIn(0f, (width - 1).toFloat())
        rawY = fy.coerceIn(0f, (height - 1).toFloat())
        return ScreenPixelPoint(x, y)
    }

    fun resize(newWidth: Int, newHeight: Int) {
        width = maxOf(1, newWidth)
        height = maxOf(1, newHeight)
        rawX = rawX.coerceIn(0f, (width - 1).toFloat())
        rawY = rawY.coerceIn(0f, (height - 1).toFloat())
    }

    fun onTap(button: Int = ScreenPointerButtons.LEFT): List<ScreenHostMessage.Pointer> {
        val cx = x
        val cy = y
        buttonsMask = ScreenPointerButtons.NONE
        return listOf(
            ScreenHostMessage.Pointer(cx, cy, button),
            ScreenHostMessage.Pointer(cx, cy, ScreenPointerButtons.NONE),
        )
    }

    fun onTwoFingerTap(): List<ScreenHostMessage.Pointer> = onTap(ScreenPointerButtons.RIGHT)

    fun beginDrag(button: Int = ScreenPointerButtons.LEFT): ScreenHostMessage.Pointer {
        buttonsMask = button
        return ScreenHostMessage.Pointer(x, y, buttonsMask)
    }

    fun moveDrag(dx: Float, dy: Float, dtMs: Long = 16L, gain: Float = 1.0f): ScreenHostMessage.Pointer {
        val pos = applyDelta(dx, dy, dtMs, gain)
        return ScreenHostMessage.Pointer(pos.x, pos.y, buttonsMask)
    }

    fun endDrag(): ScreenHostMessage.Pointer {
        buttonsMask = ScreenPointerButtons.NONE
        return ScreenHostMessage.Pointer(x, y, ScreenPointerButtons.NONE)
    }

    fun accumulateScroll(dx: Float, dy: Float, step: Float = DEFAULT_SCROLL_STEP): Pair<Int, Int>? {
        val effectiveStep = maxOf(1f, step)
        scrollX += dx
        scrollY += dy
        val sx = truncate(scrollX / effectiveStep).toInt()
        val sy = truncate(scrollY / effectiveStep).toInt()
        if (sx == 0 && sy == 0) return null
        scrollX -= sx * effectiveStep
        scrollY -= sy * effectiveStep
        return (-sx) to (-sy)
    }

    fun resetScrollRemainder() {
        scrollX = 0f
        scrollY = 0f
    }

    companion object {
        const val DEFAULT_SCROLL_STEP: Float = 24f
        private const val ACCEL_KNEE_PX_PER_SEC: Float = 200f
        private const val ACCEL_SLOPE: Float = 1200f
        private const val MAX_ACCEL_BONUS: Float = 2.5f
    }
}
