package net.potafree.shinphony.feature.terminal

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.feature.terminal.input.KeyRepeater
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

@OptIn(ExperimentalCoroutinesApi::class)
class KeyRepeaterTest {

    @Test
    fun shortTapUnderInitialDelayFiresOnceWithZeroTrailingWakeups() = runTest(StandardTestDispatcher()) {
        val repeater = KeyRepeater()
        var fires = 0

        repeater.startHold(this) { fires++ }
        assertEquals(1, fires)
        assertTrue(repeater.isRepeating)

        advanceTimeBy(250L)
        runCurrent()
        assertEquals(1, fires)

        repeater.release()
        assertFalse(repeater.isRepeating)

        // Advance well past initial delay + repeat intervals -> zero trailing wakeups.
        advanceTimeBy(5_000L)
        advanceUntilIdle()
        assertEquals(1, fires)
    }

    @Test
    fun hold600msFiresInitialPlusFiveRepeatsAndStopsImmediatelyOnRelease() = runTest(StandardTestDispatcher()) {
        val repeater = KeyRepeater(
            initialDelayMs = KeyRepeater.INITIAL_DELAY_MS,
            repeatIntervalMs = KeyRepeater.REPEAT_INTERVAL_MS,
        )
        var fires = 0

        repeater.startHold(this) { fires++ }
        // t = 0: initial (1)
        assertEquals(1, fires)

        // t = 379ms: before initial delay -> still 1
        advanceTimeBy(379L)
        runCurrent()
        assertEquals(1, fires)

        // t = 380ms: repeat 1 (total 2)
        advanceTimeBy(1L)
        runCurrent()
        assertEquals(2, fires)

        // t = 600ms: 380 + 4*55 = 600 -> repeats at 380, 435, 490, 545, 600 -> 1 initial + 5 repeats = 6
        advanceTimeBy(220L)
        runCurrent()
        assertEquals(6, fires)

        // Release stops immediately with 0 trailing wakeups.
        repeater.release()
        assertFalse(repeater.isRepeating)
        advanceTimeBy(5_000L)
        advanceUntilIdle()
        assertEquals(6, fires)
    }

    @Test
    fun safetyCapStopsUnboundedHoldAtMaxRepeatSteps() = runTest(StandardTestDispatcher()) {
        val repeater = KeyRepeater()
        var fires = 0

        repeater.startHold(this) { fires++ }
        advanceUntilIdle()

        assertEquals(1 + KeyRepeater.MAX_REPEAT_STEPS, fires)
        assertFalse(repeater.isRepeating)
    }

    @Test
    fun repeatableActionSetMatchesDirectionalBackspaceAndTabOnly() {
        val expectedRepeatable = setOf(
            TerminalAccessoryAction.ARROW_LEFT,
            TerminalAccessoryAction.ARROW_RIGHT,
            TerminalAccessoryAction.ARROW_UP,
            TerminalAccessoryAction.ARROW_DOWN,
            TerminalAccessoryAction.BACKSPACE,
            TerminalAccessoryAction.TAB,
        )
        expectedRepeatable.forEach { action ->
            assertTrue("Expected $action to be repeatable", KeyRepeater.isRepeatable(action))
        }
        assertFalse(KeyRepeater.isRepeatable(TerminalAccessoryAction.ENTER))
        assertFalse(KeyRepeater.isRepeatable(TerminalAccessoryAction.CTRL_C))
        assertFalse(KeyRepeater.isRepeatable(TerminalAccessoryAction.PASTE))
        assertFalse(KeyRepeater.isRepeatable(TerminalAccessoryAction.SPACE))
    }
}
