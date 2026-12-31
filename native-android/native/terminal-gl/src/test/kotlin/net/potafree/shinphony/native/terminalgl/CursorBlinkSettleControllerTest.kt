package net.potafree.shinphony.native.terminalgl

import net.potafree.shinphony.kit.ManualClock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CursorBlinkSettleControllerTest {
    @Test
    fun blinksDuringFifteenSecondWindowAndSettlesSteadyOnWithZeroWakeups() {
        val clock = ManualClock(initialMillis = 1_000L)
        val controller = CursorBlinkSettleController(
            clock = clock,
            settleTimeoutMs = 15_000L,
            blinkHalfPeriodMs = 530L,
        )
        controller.onActivity()

        // Immediately after activity: cursor ON, next blink scheduled in 530ms.
        assertTrue(controller.isCursorDrawn())
        assertTrue(controller.shouldScheduleNextBlink())
        assertEquals(530L, controller.nextBlinkDelayMs())

        // After 530ms: cursor toggles OFF, next blink in 530ms.
        clock.advanceBy(530L)
        assertFalse(controller.isCursorDrawn())
        assertEquals(530L, controller.nextBlinkDelayMs())

        // After 1060ms: cursor toggles back ON.
        clock.advanceBy(530L)
        assertTrue(controller.isCursorDrawn())
        assertEquals(530L, controller.nextBlinkDelayMs())

        // Advance to 14_800ms elapsed: next blink toggle is at 14_840ms (40ms away).
        clock.advanceBy(13_740L)
        assertTrue(controller.shouldScheduleNextBlink())
        assertEquals(40L, controller.nextBlinkDelayMs())

        // At 14_840ms elapsed: remaining settle time is 160ms (< 530ms half-period).
        clock.advanceBy(40L)
        assertTrue(controller.shouldScheduleNextBlink())
        assertEquals(160L, controller.nextBlinkDelayMs())

        // At exactly 15_000ms elapsed: settled steady-on, ZERO further callbacks!
        clock.advanceBy(160L)
        assertTrue(controller.isCursorDrawn())
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())

        // Long idle: stays steady-on with 0 wakeups.
        clock.advanceBy(60_000L)
        assertTrue(controller.isCursorDrawn())
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())
    }

    @Test
    fun newActivityResetsSettleWindow() {
        val clock = ManualClock(initialMillis = 0L)
        val controller = CursorBlinkSettleController(clock = clock, settleTimeoutMs = 400L, blinkHalfPeriodMs = 150L)
        controller.onActivity()
        clock.advanceBy(500L)
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())

        controller.onActivity()
        assertTrue(controller.isCursorDrawn())
        assertTrue(controller.shouldScheduleNextBlink())
        assertEquals(150L, controller.nextBlinkDelayMs())
    }

    @Test
    fun powerSaveModeAndPauseImmediatelySuppressWakeups() {
        val clock = ManualClock(initialMillis = 0L)
        val controller = CursorBlinkSettleController(clock = clock)
        controller.onActivity()
        assertTrue(controller.shouldScheduleNextBlink())

        controller.powerSaveMode = true
        assertTrue(controller.isCursorDrawn())
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())

        controller.powerSaveMode = false
        assertTrue(controller.shouldScheduleNextBlink())

        controller.visibleAndResumed = false
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())

        controller.visibleAndResumed = true
        controller.cursorVisibleFromTerminal = false
        assertFalse(controller.isCursorDrawn())
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())
    }

    @Test
    fun disablingBlinkKeepsCursorSteadyOnWithZeroWakeups() {
        val clock = ManualClock(initialMillis = 0L)
        val controller = CursorBlinkSettleController(clock = clock)
        controller.blinkEnabled = false
        controller.onActivity()

        assertTrue(controller.isCursorDrawn())
        assertFalse(controller.shouldScheduleNextBlink())
        assertNull(controller.nextBlinkDelayMs())
    }
}
