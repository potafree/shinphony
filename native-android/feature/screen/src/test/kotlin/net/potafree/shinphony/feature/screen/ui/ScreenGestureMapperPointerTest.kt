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

class ScreenGestureMapperPointerTest {

    private fun newMapper(mode: ScreenInputMode = ScreenInputMode.TRACKPAD): ScreenGestureMapper {
        val viewport = ScreenViewport(ScreenSize(1000f, 500f), ScreenSize(2000f, 1000f))
        val trackpad = ScreenTrackpadState(2000, 1000)
        return ScreenGestureMapper(viewport, trackpad, mode)
    }

    @Test
    fun onPointerHover_movesRemoteCursorDirectlyWithoutPressingButtons() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val events = mapper.onPointerHover(ScreenPoint(250f, 125f))

        assertEquals(
            listOf(ScreenGestureEvent.Pointer(500, 250, ScreenPointerButtons.NONE)),
            events,
        )
        assertEquals(500, mapper.trackpad.x)
        assertEquals(250, mapper.trackpad.y)
    }

    @Test
    fun onPointerHover_clampsOutOfBoundsCoordinatesToFramebuffer() {
        val mapper = newMapper(ScreenInputMode.DIRECT_TOUCH)
        val events = mapper.onPointerHover(ScreenPoint(2000f, -40f))

        assertEquals(
            listOf(ScreenGestureEvent.Pointer(1999, 0, ScreenPointerButtons.NONE)),
            events,
        )
    }

    @Test
    fun onSecondaryClick_emitsRightButtonDownThenUpAtHoveredPixel() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val events = mapper.onSecondaryClick(ScreenPoint(300f, 150f))

        assertEquals(
            listOf(
                ScreenGestureEvent.Pointer(600, 300, ScreenPointerButtons.RIGHT),
                ScreenGestureEvent.Pointer(600, 300, ScreenPointerButtons.NONE),
            ),
            events,
        )
        assertEquals(600, mapper.trackpad.x)
        assertEquals(300, mapper.trackpad.y)
    }

    @Test
    fun onMouseWheel_emitsScrollEventAtPointerPosition() {
        val mapper = newMapper(ScreenInputMode.TRACKPAD)
        val events = mapper.onMouseWheel(ScreenPoint(400f, 200f), dx = 1f, dy = -3f)

        assertEquals(
            listOf(ScreenGestureEvent.Scroll(x = 800, y = 400, dx = 1, dy = -3)),
            events,
        )
    }

    @Test
    fun onMouseWheel_ignoresZeroDeltaAndAccumulatesFractionalTicks() {
        val mapper = newMapper(ScreenInputMode.DIRECT_TOUCH)
        assertTrue(mapper.onMouseWheel(ScreenPoint(100f, 100f), dx = 0f, dy = 0f).isEmpty())
        assertTrue(mapper.onMouseWheel(ScreenPoint(100f, 100f), dx = 0f, dy = 0.6f).isEmpty())
        val second = mapper.onMouseWheel(ScreenPoint(100f, 100f), dx = 0f, dy = 0.6f)
        assertEquals(
            listOf(ScreenGestureEvent.Scroll(x = 200, y = 200, dx = 0, dy = 1)),
            second,
        )
    }
}
