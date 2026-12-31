package net.potafree.shinphony.feature.screen.ui

import net.potafree.shinphony.core.screenproto.ScreenInputMode
import net.potafree.shinphony.core.screenproto.ScreenPoint
import net.potafree.shinphony.core.screenproto.ScreenPointerButtons
import net.potafree.shinphony.core.screenproto.ScreenSize
import net.potafree.shinphony.core.screenproto.ScreenTrackpadState
import net.potafree.shinphony.core.screenproto.ScreenViewport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ScreenGestureMapperTest {

    private fun newMapper(mode: ScreenInputMode): ScreenGestureMapper {
        val viewport = ScreenViewport(ScreenSize(1000f, 500f), ScreenSize(2000f, 1000f))
        val trackpad = ScreenTrackpadState(2000, 1000)
        return ScreenGestureMapper(viewport, trackpad, mode)
    }

    @Test
    fun directTouch_singleTap_mapsToClampedFramePixelLeftClick() {
        val mapper = newMapper(ScreenInputMode.DIRECT_TOUCH)
        val events = mapper.onSingleTap(ScreenPoint(250f, 125f))

        assertEquals(
            listOf(
                ScreenGestureEvent.Pointer(500, 250, ScreenPointerButtons.LEFT),
                ScreenGestureEvent.Pointer(500, 250, ScreenPointerButtons.NONE),
            ),
            events,
        )
    }

    @Test
    fun directTouch_singleDrag_whenUnzoomed_emitsPointerDrag() {
        val mapper = newMapper(ScreenInputMode.DIRECT_TOUCH)
        val start = mapper.onSingleDragStart(ScreenPoint(100f, 100f))
        val move = mapper.onSingleDrag(ScreenPoint(200f, 150f), ScreenPoint(100f, 50f))
        val end = mapper.onSingleDragEnd(ScreenPoint(200f, 150f))

        assertEquals(listOf(ScreenGestureEvent.Pointer(200, 200, ScreenPointerButtons.LEFT)), start)
        assertEquals(listOf(ScreenGestureEvent.Pointer(400, 300, ScreenPointerButtons.LEFT)), move)
        assertEquals(listOf(ScreenGestureEvent.Pointer(400, 300, ScreenPointerButtons.NONE)), end)
    }

    @Test
    fun directTouch_singleDrag_whenZoomed_pansViewport() {
        val mapper = newMapper(ScreenInputMode.DIRECT_TOUCH)
        mapper.onPinchZoom(2f, ScreenPoint(500f, 250f))

        val events = mapper.onSingleDrag(ScreenPoint(450f, 250f), ScreenPoint(-50f, 0f))

        assertEquals(1, events.size)
        assertTrue(events.first() is ScreenGestureEvent.ViewportChanged)
        val vc = events.first() as ScreenGestureEvent.ViewportChanged
        assertEquals(2f, vc.zoom, 0.001f)
    }

    @Test
    fun trackpad_singleTap_emitsLeftClickAtVirtualCursor() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val events = mapper.onSingleTap(ScreenPoint(10f, 10f))

        assertEquals(
            listOf(
                ScreenGestureEvent.Pointer(1000, 500, ScreenPointerButtons.LEFT),
                ScreenGestureEvent.Pointer(1000, 500, ScreenPointerButtons.NONE),
            ),
            events,
        )
    }

    @Test
    fun trackpad_relativeDrag_movesVirtualCursorWithoutClicking() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val startX = mapper.trackpad.x
        val events = mapper.onSingleDrag(ScreenPoint(300f, 200f), ScreenPoint(20f, 10f), dtMs = 50L)

        assertEquals(1, events.size)
        val ptr = events.first() as ScreenGestureEvent.Pointer
        assertEquals(ScreenPointerButtons.NONE, ptr.buttons)
        assertTrue("Expected cursor to move right from $startX to ${ptr.x}", ptr.x > startX)
    }

    @Test
    fun trackpad_dragWithButtonDown_holdsLeftButton() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val start = mapper.onSingleDragStart(ScreenPoint(200f, 200f), isDragButtonDown = true)
        val move = mapper.onSingleDrag(ScreenPoint(220f, 210f), ScreenPoint(20f, 10f), isDragButtonDown = true)
        val end = mapper.onSingleDragEnd(ScreenPoint(220f, 210f))

        assertEquals(ScreenPointerButtons.LEFT, (start.first() as ScreenGestureEvent.Pointer).buttons)
        assertEquals(ScreenPointerButtons.LEFT, (move.first() as ScreenGestureEvent.Pointer).buttons)
        assertEquals(ScreenPointerButtons.NONE, (end.first() as ScreenGestureEvent.Pointer).buttons)
    }

    @Test
    fun twoFingerTap_emitsRightClick_directAndTrackpad() {
        val direct = newMapper(ScreenInputMode.DIRECT_TOUCH)
        assertEquals(
            listOf(
                ScreenGestureEvent.Pointer(600, 300, ScreenPointerButtons.RIGHT),
                ScreenGestureEvent.Pointer(600, 300, ScreenPointerButtons.NONE),
            ),
            direct.onTwoFingerTap(ScreenPoint(300f, 150f)),
        )

        val trackpad = newMapper(ScreenInputMode.TRACKPAD)
        assertEquals(
            listOf(
                ScreenGestureEvent.Pointer(1000, 500, ScreenPointerButtons.RIGHT),
                ScreenGestureEvent.Pointer(1000, 500, ScreenPointerButtons.NONE),
            ),
            trackpad.onTwoFingerTap(ScreenPoint(50f, 50f)),
        )
    }

    @Test
    fun twoFingerVerticalDrag_emitsScrollEvents() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val events = mapper.onTwoFingerScroll(ScreenPoint(500f, 250f), dx = 0f, dy = 48f)

        assertEquals(1, events.size)
        val scroll = events.first() as ScreenGestureEvent.Scroll
        assertEquals(-2, scroll.dy)
    }

    @Test
    fun pinchZoomAndPan_updatesViewportAndResets() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val zoomEvents = mapper.onTwoFingerTransform(
            centroid = ScreenPoint(500f, 250f),
            panDelta = ScreenPoint(-20f, -10f),
            zoomFactor = 2.5f,
        )
        assertTrue(zoomEvents.first() is ScreenGestureEvent.ViewportChanged)
        assertEquals(2.5f, mapper.viewport.zoom, 0.001f)

        val resetEvents = mapper.onResetZoom()
        assertEquals(1f, mapper.viewport.zoom, 0.001f)
        assertTrue(resetEvents.any { it is ScreenGestureEvent.ViewportChanged })
        assertTrue(resetEvents.any { it is ScreenGestureEvent.RegionRequest && it.rect == null })
    }
}
