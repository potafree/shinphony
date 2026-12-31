package net.potafree.shinphony.core.screenproto

import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.roundToInt

/**
 * Pure JVM coordinate mapper between viewport points and remote framebuffer pixels
 * (aspect-fit letterbox rect, pinch-zoom 1f..6f, clamped pan, elastic overscroll, region policy).
 */
data class ScreenSize(val width: Float, val height: Float) {
    companion object {
        val ZERO = ScreenSize(0f, 0f)
    }
}

data class ScreenPoint(val x: Float, val y: Float) {
    companion object {
        val ZERO = ScreenPoint(0f, 0f)
    }
}

data class ScreenPixelPoint(val x: Int, val y: Int)

data class ScreenRect(
    val x: Float,
    val y: Float,
    val width: Float,
    val height: Float,
) {
    val minX: Float get() = x
    val minY: Float get() = y
    val maxX: Float get() = x + width
    val maxY: Float get() = y + height
    val midX: Float get() = x + width / 2f
    val midY: Float get() = y + height / 2f

    fun intersect(other: ScreenRect): ScreenRect? {
        val left = maxOf(minX, other.minX)
        val top = maxOf(minY, other.minY)
        val right = minOf(maxX, other.maxX)
        val bottom = minOf(maxY, other.maxY)
        if (right <= left || bottom <= top) return null
        return ScreenRect(left, top, right - left, bottom - top)
    }

    companion object {
        val ZERO = ScreenRect(0f, 0f, 0f, 0f)
    }
}

class ScreenCursorShape(
    pngData: ByteArray,
    val hotX: Int,
    val hotY: Int,
    val width: Int,
    val height: Int,
) {
    val pngData: ByteArray = pngData.copyOf()

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ScreenCursorShape) return false
        return hotX == other.hotX &&
            hotY == other.hotY &&
            width == other.width &&
            height == other.height &&
            pngData.contentEquals(other.pngData)
    }

    override fun hashCode(): Int {
        var result = pngData.contentHashCode()
        result = 31 * result + hotX
        result = 31 * result + hotY
        result = 31 * result + width
        result = 31 * result + height
        return result
    }
}

data class ScreenCursorState(
    val x: Int = 0,
    val y: Int = 0,
    val isVisible: Boolean = false,
    val shape: ScreenCursorShape? = null,
)

data class ScreenCaretState(
    val rect: ScreenRect,
    val source: Int,
)

class ScreenViewport(
    viewSize: ScreenSize,
    frameSize: ScreenSize,
    val maxZoom: Float = MAX_ZOOM,
) {
    var viewSize: ScreenSize = viewSize
        private set
    var frameSize: ScreenSize = frameSize
        private set
    var zoom: Float = MIN_ZOOM
        private set
    var origin: ScreenPoint = ScreenPoint.ZERO
        private set
    var overscroll: ScreenPoint = ScreenPoint.ZERO
        private set

    init {
        clampOrigin()
    }

    val fitScale: Float
        get() {
            if (frameSize.width <= 0f || frameSize.height <= 0f || viewSize.width <= 0f || viewSize.height <= 0f) {
                return 1f
            }
            return minOf(viewSize.width / frameSize.width, viewSize.height / frameSize.height)
        }

    val scale: Float get() = fitScale * zoom

    val isOverscrolled: Boolean get() = overscroll != ScreenPoint.ZERO

    val frameRect: ScreenRect
        get() {
            val s = scale
            return ScreenRect(
                x = origin.x + overscroll.x,
                y = origin.y + overscroll.y,
                width = frameSize.width * s,
                height = frameSize.height * s,
            )
        }

    val visibleFrameRect: ScreenRect
        get() {
            if (frameSize.width <= 0f || frameSize.height <= 0f || viewSize.width <= 0f || viewSize.height <= 0f) {
                return ScreenRect.ZERO
            }
            val topLeft = toFrame(ScreenPoint.ZERO)
            val bottomRight = toFrame(ScreenPoint(viewSize.width, viewSize.height))
            val raw = ScreenRect(
                x = topLeft.x,
                y = topLeft.y,
                width = maxOf(0f, bottomRight.x - topLeft.x),
                height = maxOf(0f, bottomRight.y - topLeft.y),
            )
            return raw.intersect(ScreenRect(0f, 0f, frameSize.width, frameSize.height)) ?: ScreenRect.ZERO
        }

    fun resize(view: ScreenSize? = null, frame: ScreenSize? = null) {
        if (view != null) viewSize = view
        if (frame != null) frameSize = frame
        clampOrigin()
    }

    fun toFrame(viewPoint: ScreenPoint): ScreenPoint {
        val s = scale
        if (s <= 0f) return ScreenPoint.ZERO
        return ScreenPoint(
            x = (viewPoint.x - origin.x - overscroll.x) / s,
            y = (viewPoint.y - origin.y - overscroll.y) / s,
        )
    }

    fun toView(framePoint: ScreenPoint): ScreenPoint {
        val s = scale
        return ScreenPoint(
            x = origin.x + overscroll.x + framePoint.x * s,
            y = origin.y + overscroll.y + framePoint.y * s,
        )
    }

    fun clampedFramePixel(viewPoint: ScreenPoint): ScreenPixelPoint? {
        if (frameSize.width < 1f || frameSize.height < 1f) return null
        val framePoint = toFrame(viewPoint)
        val maxX = maxOf(0, floor(frameSize.width).toInt() - 1)
        val maxY = maxOf(0, floor(frameSize.height).toInt() - 1)
        val x = framePoint.x.roundToInt().coerceIn(0, maxX)
        val y = framePoint.y.roundToInt().coerceIn(0, maxY)
        return ScreenPixelPoint(x, y)
    }

    fun normalizedToFramePixel(nx: Float, ny: Float): ScreenPixelPoint? {
        if (frameSize.width < 1f || frameSize.height < 1f) return null
        val maxX = maxOf(0, floor(frameSize.width).toInt() - 1)
        val maxY = maxOf(0, floor(frameSize.height).toInt() - 1)
        val x = (nx.coerceIn(0f, 1f) * frameSize.width).roundToInt().coerceIn(0, maxX)
        val y = (ny.coerceIn(0f, 1f) * frameSize.height).roundToInt().coerceIn(0, maxY)
        return ScreenPixelPoint(x, y)
    }

    fun regionRectInView(region: ScreenRect): ScreenRect {
        val tl = toView(ScreenPoint(region.minX, region.minY))
        val br = toView(ScreenPoint(region.maxX, region.maxY))
        return ScreenRect(tl.x, tl.y, br.x - tl.x, br.y - tl.y)
    }

    fun cursorFrameInView(
        cursor: ScreenCursorState,
        defaultSize: ScreenSize = ScreenSize(14f, 21f),
        pointerScale: Float = 1f,
    ): ScreenRect {
        val tip = toView(ScreenPoint(cursor.x.toFloat(), cursor.y.toFloat()))
        val shape = cursor.shape
        if (shape != null && shape.width > 0 && shape.height > 0) {
            val s = scale
            return ScreenRect(
                x = tip.x - shape.hotX * s,
                y = tip.y - shape.hotY * s,
                width = shape.width * s,
                height = shape.height * s,
            )
        }
        return ScreenRect(
            x = tip.x,
            y = tip.y,
            width = defaultSize.width * pointerScale,
            height = defaultSize.height * pointerScale,
        )
    }

    fun zoomTo(newZoom: Float, anchor: ScreenPoint, atViewPoint: ScreenPoint) {
        zoom = newZoom.coerceIn(MIN_ZOOM, maxZoom)
        overscroll = ScreenPoint.ZERO
        val s = scale
        origin = ScreenPoint(atViewPoint.x - anchor.x * s, atViewPoint.y - anchor.y * s)
        clampOrigin()
    }

    fun pinch(factor: Float, focal: ScreenPoint) {
        zoomTo(zoom * factor, anchor = toFrame(focal), atViewPoint = focal)
    }

    fun toggleZoom(focal: ScreenPoint) {
        val target = if (zoom > 1.01f) MIN_ZOOM else 2f
        zoomTo(target, anchor = toFrame(focal), atViewPoint = focal)
    }

    fun resetZoom() {
        zoom = MIN_ZOOM
        overscroll = ScreenPoint.ZERO
        origin = ScreenPoint.ZERO
        clampOrigin()
    }

    fun pan(delta: ScreenPoint, elastic: Boolean = false) {
        if (!elastic) {
            overscroll = ScreenPoint.ZERO
            origin = ScreenPoint(origin.x + delta.x, origin.y + delta.y)
            clampOrigin()
            return
        }
        val s = scale
        val (ox, overX) = elasticAxis(origin.x, overscroll.x, delta.x, frameSize.width * s, viewSize.width)
        val (oy, overY) = elasticAxis(origin.y, overscroll.y, delta.y, frameSize.height * s, viewSize.height)
        origin = ScreenPoint(ox, oy)
        overscroll = ScreenPoint(overX, overY)
        clampOrigin()
    }

    fun settle(seconds: Double): Boolean {
        if (overscroll == ScreenPoint.ZERO) return false
        val keep = exp(-seconds / 0.06).toFloat()
        val nx = overscroll.x * keep
        val ny = overscroll.y * keep
        val distance = hypot(nx.toDouble(), ny.toDouble())
        overscroll = if (distance < 0.5) ScreenPoint.ZERO else ScreenPoint(nx, ny)
        return overscroll != ScreenPoint.ZERO
    }

    fun follow(framePoint: ScreenPoint, margin: Float = 24f) {
        val p = toView(framePoint)
        var dx = 0f
        var dy = 0f
        if (p.x < margin) dx = margin - p.x
        if (p.x > viewSize.width - margin) dx = viewSize.width - margin - p.x
        if (p.y < margin) dy = margin - p.y
        if (p.y > viewSize.height - margin) dy = viewSize.height - margin - p.y
        pan(ScreenPoint(dx, dy))
    }

    private fun clampOrigin() {
        val s = scale
        origin = ScreenPoint(
            x = clampAxis(origin.x, frameSize.width * s, viewSize.width),
            y = clampAxis(origin.y, frameSize.height * s, viewSize.height),
        )
    }

    companion object {
        const val MIN_ZOOM: Float = 1f
        const val MAX_ZOOM: Float = 6f
        const val RUBBER_BAND: Float = 0.35f
        const val MAX_OVERSCROLL: Float = 56f

        private fun clampAxis(current: Float, content: Float, view: Float): Float {
            if (content <= view) return (view - content) / 2f
            return current.coerceIn(view - content, 0f)
        }

        private fun elasticAxis(
            origin: Float,
            over: Float,
            delta: Float,
            content: Float,
            view: Float,
        ): Pair<Float, Float> {
            if (content <= view) return origin to 0f
            var remainingDelta = delta
            var currentOver = over
            if (currentOver != 0f && ((remainingDelta > 0f) != (currentOver > 0f))) {
                val next = currentOver + remainingDelta * RUBBER_BAND
                if (next == 0f || ((next > 0f) == (currentOver > 0f))) {
                    return origin to next
                }
                remainingDelta = next / RUBBER_BAND
                currentOver = 0f
            }
            val low = view - content
            val moved = origin + remainingDelta
            val clamped = moved.coerceIn(low, 0f)
            val pulled = (currentOver + (moved - clamped) * RUBBER_BAND).coerceIn(-MAX_OVERSCROLL, MAX_OVERSCROLL)
            return clamped to pulled
        }
    }
}

object ScreenRegionPolicy {
    const val REGION_ZOOM_THRESHOLD: Float = 1.5f

    fun wantedRegion(
        zoom: Float,
        visible: ScreenRect,
        frame: ScreenSize,
        current: ScreenRect? = null,
    ): ScreenRect? {
        if (zoom <= REGION_ZOOM_THRESHOLD ||
            frame.width <= 0f || frame.height <= 0f ||
            visible.width <= 0f || visible.height <= 0f
        ) {
            return null
        }
        if (current != null &&
            current.minX <= visible.minX &&
            current.minY <= visible.minY &&
            current.maxX >= visible.maxX &&
            current.maxY >= visible.maxY &&
            visible.width * visible.height >= 0.4f * current.width * current.height
        ) {
            return current
        }
        val marginX = visible.width * 0.25f
        val marginY = visible.height * 0.25f
        fun roundDownEven(v: Float): Float = floor(v / 2f) * 2f
        fun roundUpEven(v: Float): Float = ceil(v / 2f) * 2f

        val left = maxOf(0f, roundDownEven(visible.minX - marginX))
        val top = maxOf(0f, roundDownEven(visible.minY - marginY))
        val right = minOf(frame.width, roundUpEven(visible.maxX + marginX))
        val bottom = minOf(frame.height, roundUpEven(visible.maxY + marginY))
        if (right <= left || bottom <= top) return null
        return ScreenRect(left, top, right - left, bottom - top)
    }
}
