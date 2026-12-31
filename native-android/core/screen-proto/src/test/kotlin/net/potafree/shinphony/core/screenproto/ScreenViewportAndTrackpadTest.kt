package net.potafree.shinphony.core.screenproto

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ScreenViewportAndTrackpadTest {
    @Test
    fun viewportLetterboxZoomClampPanAndCoordinateConversion() {
        val viewport = ScreenViewport(
            viewSize = ScreenSize(1000f, 1000f),
            frameSize = ScreenSize(1920f, 1080f),
        )
        // Fit scale = 1000 / 1920
        val expectedScale = 1000f / 1920f
        assertEquals(expectedScale, viewport.fitScale, 1e-4f)
        val rect = viewport.frameRect
        assertEquals(0f, rect.x, 1e-2f)
        assertEquals((1000f - 1080f * expectedScale) / 2f, rect.y, 1e-2f)
        assertEquals(1000f, rect.width, 1e-2f)

        // Round-trip view <-> frame
        val centerFrame = viewport.toFrame(ScreenPoint(500f, 500f))
        assertEquals(960f, centerFrame.x, 1e-1f)
        assertEquals(540f, centerFrame.y, 1e-1f)
        val backToView = viewport.toView(centerFrame)
        assertEquals(500f, backToView.x, 1e-1f)
        assertEquals(500f, backToView.y, 1e-1f)

        // Pinch zoom clamped to 1f..6f
        viewport.pinch(factor = 10f, focal = ScreenPoint(500f, 500f))
        assertEquals(6f, viewport.zoom, 1e-4f)
        viewport.pinch(factor = 0.05f, focal = ScreenPoint(500f, 500f))
        assertEquals(1f, viewport.zoom, 1e-4f)

        // Zoom in & clamp pan
        viewport.zoomTo(3f, anchor = ScreenPoint(960f, 540f), atViewPoint = ScreenPoint(500f, 500f))
        viewport.pan(ScreenPoint(50_000f, 50_000f))
        assertTrue(viewport.origin.x <= 0f)
        assertTrue(viewport.origin.y <= 0f)

        // Clamped pixel & normalized mapping
        val clamped = viewport.clampedFramePixel(ScreenPoint(-100f, -100f))
        assertNotNull(clamped)
        assertEquals(0, clamped!!.x)
        assertEquals(0, clamped.y)
        val norm = viewport.normalizedToFramePixel(0.5f, 0.5f)
        assertEquals(ScreenPixelPoint(960, 540), norm)

        // Region policy active above 1.5x zoom
        val region = ScreenRegionPolicy.wantedRegion(
            zoom = viewport.zoom,
            visible = viewport.visibleFrameRect,
            frame = viewport.frameSize,
        )
        assertNotNull(region)
        assertEquals(0f, region!!.x % 2f, 1e-4f)

        viewport.resetZoom()
        assertEquals(1f, viewport.zoom, 1e-4f)
        assertNull(ScreenRegionPolicy.wantedRegion(viewport.zoom, viewport.visibleFrameRect, viewport.frameSize))
    }

    @Test
    fun trackpadDeltaAccelerationTapTwoFingerTapDragAndScroll() {
        val trackpad = ScreenTrackpadState(width = 1920, height = 1080)
        assertEquals(960, trackpad.x)
        assertEquals(540, trackpad.y)

        // Small slow delta moves modestly; fast delta accelerates further
        val slowPos = trackpad.applyDelta(dx = 4f, dy = 0f, dtMs = 32L)
        val slowDist = slowPos.x - 960
        trackpad.moveTo(960f, 540f)
        val fastPos = trackpad.applyDelta(dx = 40f, dy = 0f, dtMs = 8L)
        val fastDist = fastPos.x - 960
        assertTrue(fastDist > slowDist * 10, "Fast delta ($fastDist) should accelerate vs slow ($slowDist)")

        // Tap & two-finger tap
        val tap = trackpad.onTap()
        assertEquals(2, tap.size)
        assertEquals(ScreenPointerButtons.LEFT, tap[0].buttons)
        assertEquals(ScreenPointerButtons.NONE, tap[1].buttons)

        val rightTap = trackpad.onTwoFingerTap()
        assertEquals(2, rightTap.size)
        assertEquals(ScreenPointerButtons.RIGHT, rightTap[0].buttons)
        assertEquals(ScreenPointerButtons.NONE, rightTap[1].buttons)

        // Drag lifecycle
        val down = trackpad.beginDrag()
        assertTrue(trackpad.isDragging)
        assertEquals(ScreenPointerButtons.LEFT, down.buttons)
        val move = trackpad.moveDrag(dx = 12f, dy = -6f, dtMs = 16L)
        assertEquals(ScreenPointerButtons.LEFT, move.buttons)
        val up = trackpad.endDrag()
        assertFalse(trackpad.isDragging)
        assertEquals(ScreenPointerButtons.NONE, up.buttons)

        // Scroll accumulation
        assertNull(trackpad.accumulateScroll(dx = 5f, dy = 10f))
        val scroll = trackpad.accumulateScroll(dx = 0f, dy = 20f)
        assertEquals(0 to -1, scroll)
    }
}
