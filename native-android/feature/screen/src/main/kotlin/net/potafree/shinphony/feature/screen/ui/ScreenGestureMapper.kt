package net.potafree.shinphony.feature.screen.ui

import kotlin.math.abs
import kotlin.math.truncate
import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenPoint
import net.potafree.shinphony.core.screenproto.ScreenPointerButtons
import net.potafree.shinphony.core.screenproto.ScreenRect
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenTrackpadState
import net.potafree.shinphony.core.screenproto.ScreenViewport

sealed class ScreenGestureEvent {
    data class Pointer(val x: Int, val y: Int, val buttons: Int) : ScreenGestureEvent()
    data class Scroll(val x: Int, val y: Int, val dx: Int, val dy: Int) : ScreenGestureEvent()
    data class ViewportChanged(val zoom: Float, val visibleFrameRect: ScreenRect) : ScreenGestureEvent()
    data class RegionRequest(val rect: ScreenRect?) : ScreenGestureEvent()
    data object ToggleControls : ScreenGestureEvent()
}

/**
 * Pure gesture-to-Engine-C mapper built directly on [ScreenViewport] and [ScreenTrackpadState].
 * Supports Direct Touch, relative virtual Trackpad, two-finger right-click, two-finger vertical
 * scroll, and pinch-zoom/pan.
 */
class ScreenGestureMapper(
    val viewport: ScreenViewport,
    val trackpad: ScreenTrackpadState,
    var inputMode: ScreenInputMode = ScreenInputMode.TRACKPAD,
) {
    private var lastPointerX: Int = trackpad.x
    private var lastPointerY: Int = trackpad.y
    private var directDragActive: Boolean = false
    private var mouseWheelRemainderX: Float = 0f
    private var mouseWheelRemainderY: Float = 0f

    fun resize(viewSize: ScreenSize, frameSize: ScreenSize) {
        viewport.resize(view = viewSize, frame = frameSize)
        if (frameSize.width >= 1f && frameSize.height >= 1f) {
            trackpad.resize(frameSize.width.toInt(), frameSize.height.toInt())
        }
    }

    fun onSingleTap(viewPoint: ScreenPoint): List<ScreenGestureEvent> {
        return when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> {
                val px = viewport.clampedFramePixel(viewPoint) ?: return emptyList()
                trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
                lastPointerX = px.x
                lastPointerY = px.y
                listOf(
                    ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.LEFT),
                    ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.NONE),
                )
            }
            ScreenInputMode.TRACKPAD -> {
                trackpad.onTap(ScreenPointerButtons.LEFT).map {
                    lastPointerX = it.x
                    lastPointerY = it.y
                    ScreenGestureEvent.Pointer(it.x, it.y, it.buttons)
                }
            }
        }
    }

    fun onDoubleTap(viewPoint: ScreenPoint): List<ScreenGestureEvent> {
        return when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> {
                viewport.toggleZoom(viewPoint)
                listOf(ScreenGestureEvent.ViewportChanged(viewport.zoom, viewport.visibleFrameRect))
            }
            ScreenInputMode.TRACKPAD -> {
                onSingleTap(viewPoint) + onSingleTap(viewPoint)
            }
        }
    }

    fun onSingleDragStart(
        viewPoint: ScreenPoint,
        isDragButtonDown: Boolean = false,
    ): List<ScreenGestureEvent> {
        return when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> {
                if (viewport.zoom > 1.01f && !isDragButtonDown) {
                    directDragActive = false
                    emptyList()
                } else {
                    val px = viewport.clampedFramePixel(viewPoint) ?: return emptyList()
                    trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
                    directDragActive = true
                    lastPointerX = px.x
                    lastPointerY = px.y
                    listOf(ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.LEFT))
                }
            }
            ScreenInputMode.TRACKPAD -> {
                if (isDragButtonDown) {
                    val ptr = trackpad.beginDrag(ScreenPointerButtons.LEFT)
                    lastPointerX = ptr.x
                    lastPointerY = ptr.y
                    listOf(ScreenGestureEvent.Pointer(ptr.x, ptr.y, ptr.buttons))
                } else {
                    emptyList()
                }
            }
        }
    }

    fun onSingleDrag(
        viewPoint: ScreenPoint,
        delta: ScreenPoint,
        dtMs: Long = 16L,
        isDragButtonDown: Boolean = false,
    ): List<ScreenGestureEvent> {
        return when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> {
                if (viewport.zoom > 1.01f && !directDragActive && !isDragButtonDown) {
                    viewport.pan(delta, elastic = false)
                    listOf(ScreenGestureEvent.ViewportChanged(viewport.zoom, viewport.visibleFrameRect))
                } else {
                    val px = viewport.clampedFramePixel(viewPoint) ?: return emptyList()
                    trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
                    directDragActive = true
                    lastPointerX = px.x
                    lastPointerY = px.y
                    listOf(ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.LEFT))
                }
            }
            ScreenInputMode.TRACKPAD -> {
                val safeScale = maxOf(0.01f, viewport.scale)
                val scaledDx = delta.x / safeScale
                val scaledDy = delta.y / safeScale
                if (isDragButtonDown || trackpad.isDragging) {
                    val ptr = trackpad.moveDrag(scaledDx, scaledDy, dtMs = dtMs)
                    lastPointerX = ptr.x
                    lastPointerY = ptr.y
                    listOf(ScreenGestureEvent.Pointer(ptr.x, ptr.y, ptr.buttons))
                } else {
                    val pos = trackpad.applyDelta(scaledDx, scaledDy, dtMs = dtMs)
                    lastPointerX = pos.x
                    lastPointerY = pos.y
                    listOf(ScreenGestureEvent.Pointer(pos.x, pos.y, ScreenPointerButtons.NONE))
                }
            }
        }
    }

    fun onSingleDragEnd(viewPoint: ScreenPoint): List<ScreenGestureEvent> {
        return when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> {
                if (!directDragActive) return emptyList()
                directDragActive = false
                val px = viewport.clampedFramePixel(viewPoint)
                val x = px?.x ?: lastPointerX
                val y = px?.y ?: lastPointerY
                listOf(ScreenGestureEvent.Pointer(x, y, ScreenPointerButtons.NONE))
            }
            ScreenInputMode.TRACKPAD -> {
                if (!trackpad.isDragging) return emptyList()
                val ptr = trackpad.endDrag()
                lastPointerX = ptr.x
                lastPointerY = ptr.y
                listOf(ScreenGestureEvent.Pointer(ptr.x, ptr.y, ptr.buttons))
            }
        }
    }

    fun onTwoFingerTap(viewCentroid: ScreenPoint): List<ScreenGestureEvent> {
        return when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> {
                val px = viewport.clampedFramePixel(viewCentroid) ?: return emptyList()
                trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
                lastPointerX = px.x
                lastPointerY = px.y
                listOf(
                    ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.RIGHT),
                    ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.NONE),
                )
            }
            ScreenInputMode.TRACKPAD -> {
                trackpad.onTwoFingerTap().map {
                    lastPointerX = it.x
                    lastPointerY = it.y
                    ScreenGestureEvent.Pointer(it.x, it.y, it.buttons)
                }
            }
        }
    }

    fun onTwoFingerScroll(viewCentroid: ScreenPoint, dx: Float, dy: Float): List<ScreenGestureEvent> {
        val delta = trackpad.accumulateScroll(dx, dy) ?: return emptyList()
        val anchor = when (inputMode) {
            ScreenInputMode.DIRECT_TOUCH -> viewport.clampedFramePixel(viewCentroid)
                ?: return emptyList()
            ScreenInputMode.TRACKPAD -> null
        }
        val x = anchor?.x ?: trackpad.x
        val y = anchor?.y ?: trackpad.y
        return listOf(ScreenGestureEvent.Scroll(x, y, delta.first, delta.second))
    }

    fun onPinchZoom(
        factor: Float,
        focal: ScreenPoint,
        panDelta: ScreenPoint = ScreenPoint.ZERO,
    ): List<ScreenGestureEvent> {
        if (factor > 0f && abs(factor - 1f) > 0.0001f) {
            viewport.pinch(factor, focal)
        }
        if (panDelta.x != 0f || panDelta.y != 0f) {
            viewport.pan(panDelta, elastic = false)
        }
        return listOf(ScreenGestureEvent.ViewportChanged(viewport.zoom, viewport.visibleFrameRect))
    }

    fun onTwoFingerTransform(
        centroid: ScreenPoint,
        panDelta: ScreenPoint,
        zoomFactor: Float,
    ): List<ScreenGestureEvent> {
        return if (abs(zoomFactor - 1f) > 0.02f) {
            onPinchZoom(factor = zoomFactor, focal = centroid, panDelta = panDelta)
        } else if (abs(panDelta.y) >= abs(panDelta.x) && panDelta.y != 0f) {
            onTwoFingerScroll(centroid, dx = panDelta.x, dy = panDelta.y)
        } else if (viewport.zoom > 1.01f && (panDelta.x != 0f || panDelta.y != 0f)) {
            viewport.pan(panDelta, elastic = false)
            listOf(ScreenGestureEvent.ViewportChanged(viewport.zoom, viewport.visibleFrameRect))
        } else {
            onTwoFingerScroll(centroid, dx = panDelta.x, dy = panDelta.y)
        }
    }

    fun onPointerHover(viewPoint: ScreenPoint): List<ScreenGestureEvent> {
        val px = viewport.clampedFramePixel(viewPoint) ?: return emptyList()
        trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
        lastPointerX = px.x
        lastPointerY = px.y
        return listOf(ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.NONE))
    }

    fun onSecondaryClick(viewPoint: ScreenPoint): List<ScreenGestureEvent> {
        val px = viewport.clampedFramePixel(viewPoint) ?: return emptyList()
        trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
        lastPointerX = px.x
        lastPointerY = px.y
        return listOf(
            ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.RIGHT),
            ScreenGestureEvent.Pointer(px.x, px.y, ScreenPointerButtons.NONE),
        )
    }

    fun onMouseWheel(viewPoint: ScreenPoint, dx: Float, dy: Float): List<ScreenGestureEvent> {
        if (dx == 0f && dy == 0f) return emptyList()
        val px = viewport.clampedFramePixel(viewPoint) ?: return emptyList()
        trackpad.moveTo(px.x.toFloat(), px.y.toFloat())
        lastPointerX = px.x
        lastPointerY = px.y
        mouseWheelRemainderX += dx
        mouseWheelRemainderY += dy
        val sx = truncate(mouseWheelRemainderX).toInt()
        val sy = truncate(mouseWheelRemainderY).toInt()
        if (sx == 0 && sy == 0) return emptyList()
        mouseWheelRemainderX -= sx
        mouseWheelRemainderY -= sy
        return listOf(ScreenGestureEvent.Scroll(px.x, px.y, sx, sy))
    }

    fun onResetZoom(): List<ScreenGestureEvent> {
        viewport.resetZoom()
        trackpad.resetScrollRemainder()
        mouseWheelRemainderX = 0f
        mouseWheelRemainderY = 0f
        return listOf(
            ScreenGestureEvent.ViewportChanged(viewport.zoom, viewport.visibleFrameRect),
            ScreenGestureEvent.RegionRequest(null),
        )
    }
}
