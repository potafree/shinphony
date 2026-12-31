package net.potafree.shinphony.feature.terminal

import net.potafree.shinphony.core.models.terminal.MouseMode
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.CursorSteps
import net.potafree.shinphony.feature.terminal.input.CursorTrackpadTracker
import net.potafree.shinphony.feature.terminal.input.PromptClickPlanner
import net.potafree.shinphony.feature.terminal.input.TerminalGestureController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class PromptClickAndTrackpadTest {

    @Test
    fun promptClickPlansLeftAndRightArrowSequencesInNormalAndApplicationModes() {
        val rowText = "dev ~/repo % git status --short"
        // Prompt ends after "% " at col 13; cursor at col 23 (end of "git status").
        val cursor = TerminalCellPos(row = 2, col = 23)
        val normalModes = TerminalHostModes(
            cols = 80,
            rows = 24,
            screen = ScreenBuffer.PRIMARY,
            mouseMode = MouseMode(MouseTracking.NONE),
            applicationCursor = false,
        )

        // Tap left to col 17 ("status"): 6 steps left
        val leftPlan = PromptClickPlanner.planMove(
            cursor = cursor,
            target = TerminalCellPos(row = 2, col = 17),
            rowText = rowText,
            modes = normalModes,
        )
        assertNotNull(leftPlan)
        assertEquals(-6, leftPlan!!.steps)
        assertEquals("\u001b[D".repeat(6), leftPlan.sequence)

        // Tap right to col 29 ("short"): 6 steps right in applicationCursor mode
        val appModes = normalModes.copy(applicationCursor = true)
        val rightPlan = PromptClickPlanner.planMove(
            cursor = cursor,
            target = TerminalCellPos(row = 2, col = 29),
            rowText = rowText,
            modes = appModes,
        )
        assertNotNull(rightPlan)
        assertEquals(6, rightPlan!!.steps)
        assertEquals("\u001bOC".repeat(6), rightPlan.sequence)

        // Tap far right beyond end of typed text (col 60) clamps to end (col 31 -> +8 steps)
        val clampedRight = PromptClickPlanner.planMove(
            cursor = cursor,
            target = TerminalCellPos(row = 2, col = 60),
            rowText = rowText,
            modes = normalModes,
        )
        assertNotNull(clampedRight)
        assertEquals(8, clampedRight!!.steps)
        assertEquals("\u001b[C".repeat(8), clampedRight.sequence)
    }

    @Test
    fun promptClickGuardsAgainstNonPromptRowPrefixAltScreenAndMouseReporting() {
        val rowText = "dev ~/repo % git status"
        val cursor = TerminalCellPos(row = 2, col = 20)
        val primaryModes = TerminalHostModes(screen = ScreenBuffer.PRIMARY)

        // Tap on a different row (row 0) -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 0, col = 15),
                rowText = rowText,
                modes = primaryModes,
            ),
        )

        // Tap inside the non-editable prompt prefix ("dev ~/repo %", col 4) -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 2, col = 4),
                rowText = rowText,
                modes = primaryModes,
            ),
        )

        // Alternate screen -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 2, col = 16),
                rowText = rowText,
                modes = primaryModes.copy(screen = ScreenBuffer.ALTERNATE),
            ),
        )

        // Mouse reporting active -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 2, col = 16),
                rowText = rowText,
                modes = primaryModes.copy(mouseMode = MouseMode(MouseTracking.NORMAL)),
            ),
        )

        // P1-A: Scrolled up in scrollback history -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 2, col = 16),
                rowText = rowText,
                modes = primaryModes.copy(isAtBottom = false),
            ),
        )

        // P1-A: Hidden cursor (e.g. TUI / Claude Code / Ink) -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 2, col = 16),
                rowText = rowText,
                modes = primaryModes.copy(cursorVisible = false),
            ),
        )

        // P1-A: IME composing active -> ignored
        assertNull(
            PromptClickPlanner.planMove(
                cursor = cursor,
                target = TerminalCellPos(row = 2, col = 16),
                rowText = rowText,
                modes = primaryModes.copy(isComposing = true),
            ),
        )
    }

    @Test
    fun round2_p2c_syncSelectionNullAllowsNextTapWithoutEatingIt() {
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(cols = 60, rows = 4, screen = ScreenBuffer.PRIMARY),
            visibleRows = listOf("host % echo hello world"),
            cursorPosition = TerminalCellPos(row = 0, col = 17),
        )
        var clearedCount = 0
        var movedSteps = 0
        val gestures = TerminalGestureController(
            bridge = bridge,
            onClearSelectionWithoutIme = { clearedCount++ },
            onPromptCursorMoved = { movedSteps = it },
        )
        gestures.onLongPress(xPx = 100f, yPx = 10f)
        gestures.syncSelection(null)
        val handled = gestures.onSingleTap(xPx = 218f, yPx = 10f)
        assertTrue(handled)
        assertEquals(0, clearedCount)
        assertEquals(-5, movedSteps)
    }

    @Test
    fun gestureControllerSingleTapOnPromptSendsCursorArrowBytes() {
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(cols = 60, rows = 4, screen = ScreenBuffer.PRIMARY),
            visibleRows = listOf("host % echo hello world"),
            cursorPosition = TerminalCellPos(row = 0, col = 17),
        )
        var movedSteps = 0
        val gestures = TerminalGestureController(
            bridge = bridge,
            onPromptCursorMoved = { movedSteps = it },
        )

        // Tap col 12 ('h' in hello): x = 12 * 18 + 2 = 218, y = 10 -> 5 steps left
        val handled = gestures.onSingleTap(xPx = 218f, yPx = 10f)
        assertTrue(handled)
        assertEquals(-5, movedSteps)
        assertEquals("\u001b[D".repeat(5), bridge.sentUtf8())
    }

    @Test
    fun cursorTrackpadAccumulatesSubCellDeltasWithDeadzoneAndDominance() {
        var haptics = 0
        val tracker = CursorTrackpadTracker(
            deadzonePx = 4f,
            onStepHaptic = { haptics++ },
        )
        tracker.begin(xPx = 100f, yPx = 100f)

        // Inside 4px deadzone -> zero steps, zero haptics.
        assertEquals(
            CursorSteps.ZERO,
            tracker.update(102f, 101f, cellWidthPx = 18f, cellHeightPx = 36f, requireVerticalDominance = true),
        )
        assertEquals(0, haptics)

        // Sub-cell drag past deadzone (10px < 18px) -> still 0 steps, accumulated.
        assertEquals(
            CursorSteps.ZERO,
            tracker.update(110f, 100f, cellWidthPx = 18f, cellHeightPx = 36f, requireVerticalDominance = true),
        )
        // Additional 10px (total 20px >= 18px) -> +1 horizontal step, remainder 2px, haptic fires.
        assertEquals(
            CursorSteps(h = 1, v = 0),
            tracker.update(120f, 100f, cellWidthPx = 18f, cellHeightPx = 36f, requireVerticalDominance = true),
        )
        assertEquals(1, haptics)

        // Slight vertical wobble during horizontal scrub on primary screen -> suppressed (v = 0).
        val scrubWithWobble = tracker.update(
            xPx = 140f,
            yPx = 70f,
            cellWidthPx = 18f,
            cellHeightPx = 36f,
            requireVerticalDominance = true,
        )
        assertEquals(1, scrubWithWobble.h)
        assertEquals(0, scrubWithWobble.v)

        // Alternate screen allows immediate vertical motion without 2x dominance lock.
        tracker.begin(xPx = 100f, yPx = 100f)
        val altMove = tracker.update(
            xPx = 100f,
            yPx = 28f,
            cellWidthPx = 18f,
            cellHeightPx = 36f,
            requireVerticalDominance = false,
        )
        assertEquals(CursorSteps(h = 0, v = 2), altMove)
        assertEquals("\u001b[A\u001b[A", CursorTrackpadTracker.encodeSteps(altMove, applicationCursor = false))
        assertEquals("\u001bOA\u001bOA", CursorTrackpadTracker.encodeSteps(altMove, applicationCursor = true))
    }

    @Test
    fun cursorTrackpadCapsStepsPerUpdateAndIgnoresNonFiniteInput() {
        val tracker = CursorTrackpadTracker(deadzonePx = 0f)
        tracker.begin(0f, 0f)
        assertEquals(
            CursorSteps.ZERO,
            tracker.update(Float.NaN, 0f, cellWidthPx = 18f, cellHeightPx = 36f, requireVerticalDominance = false),
        )
        val hugeJump = tracker.update(
            xPx = 10_000f,
            yPx = 0f,
            cellWidthPx = 18f,
            cellHeightPx = 36f,
            requireVerticalDominance = false,
        )
        assertEquals(CursorTrackpadTracker.MAX_STEPS_PER_UPDATE, hugeJump.h)
        assertFalse(tracker.update(10_005f, 0f, cellWidthPx = 18f, cellHeightPx = 36f, requireVerticalDominance = false).h > 0)
    }
}
