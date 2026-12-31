package net.potafree.shinphony.feature.terminal

import net.potafree.shinphony.core.hcformat.HcDocumentSegment
import net.potafree.shinphony.core.models.terminal.CopyMode
import net.potafree.shinphony.core.models.terminal.KeyBarItem
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.MouseMode
import net.potafree.shinphony.core.models.terminal.MouseTracking
import net.potafree.shinphony.core.models.terminal.ScreenBuffer
import net.potafree.shinphony.core.models.terminal.TerminalAccessoryAction
import net.potafree.shinphony.core.models.terminal.TerminalBundledFont
import net.potafree.shinphony.core.models.terminal.TerminalCellPos
import net.potafree.shinphony.core.models.terminal.TerminalCursorStyle
import net.potafree.shinphony.core.models.terminal.TerminalFrameRateMode
import net.potafree.shinphony.core.models.terminal.TerminalPaletteChoice
import net.potafree.shinphony.core.models.terminal.TerminalSelectionRange
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.TerminalGestureController
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TerminalGestureAndWorkspaceTest {

    @Test
    fun gestureControllerRoutesPrimaryScrollbackAndAltScreenMouseWheelSgr1006() {
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(screen = ScreenBuffer.PRIMARY, mouseMode = MouseMode(MouseTracking.NONE)),
        )
        val gestures = TerminalGestureController(bridge)

        // Primary buffer: 72px scroll with 36px cellHeight -> 2 lines scrollback.
        gestures.onVerticalScroll(deltaYPx = 72f, focusXPx = 90f, focusYPx = 180f)
        assertEquals(listOf(2), bridge.scrollDeltas)
        assertEquals("", bridge.sentUtf8())

        // Alternate screen with mouse tracking -> SGR 1006 wheel reports.
        bridge.modes = TerminalHostModes(
            screen = ScreenBuffer.ALTERNATE,
            mouseMode = MouseMode(MouseTracking.NORMAL),
        )
        gestures.onVerticalScroll(deltaYPx = -72f, focusXPx = 90f, focusYPx = 180f)
        // focus (90,180) with cell (18,36) -> 0-based (col=5,row=5) -> 1-based (6,6), wheel down=65
        assertEquals("\u001b[<65;6;6M\u001b[<65;6;6M", bridge.sentUtf8())
    }

    @Test
    fun gestureControllerLongPressAndDragUpdatesSelectionAndMagnifierAndTapClearsWithoutIme() {
        val bridge = FakeTerminalHostBridge()
        var latestSelection: TerminalSelectionRange? = null
        var clearedWithoutIme = 0
        val gestures = TerminalGestureController(
            bridge = bridge,
            onSelectionChanged = { latestSelection = it },
            onClearSelectionWithoutIme = { clearedWithoutIme++ },
        )

        gestures.onLongPress(xPx = 36f, yPx = 72f)
        assertEquals(TerminalSelectionRange(TerminalCellPos(2, 2), TerminalCellPos(2, 2)), latestSelection)
        assertEquals(listOf(36f to 72f), bridge.magnifierPoints)

        gestures.onSelectionDrag(xPx = 108f, yPx = 108f)
        assertEquals(TerminalSelectionRange(TerminalCellPos(2, 2), TerminalCellPos(3, 6)), latestSelection)
        assertEquals(2, bridge.magnifierPoints.size)

        gestures.onSelectionDragEnd()
        assertEquals(1, bridge.magnifierDismissCount)

        // Single tap clears active selection without triggering IME.
        assertTrue(gestures.onSingleTap(xPx = 10f, yPx = 10f))
        assertNull(latestSelection)
        assertEquals(1, clearedWithoutIme)
    }

    @Test
    fun workspaceControllerHandlesSelectionCopyModesAndReadMessageHcFormatter() {
        val hcPayload = """<hc from="devbox/t3g1 Astra" reach="hc send t3g1">Build finished &amp; tests passed.</hc>"""
        val wrappedText = "  hello world wrapped\n  onto the next line  \n"
        val copied = mutableListOf<String>()
        var currentSample = wrappedText
        val bridge = FakeTerminalHostBridge(selectedTextProvider = { currentSample })
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "build-shell",
            onCopyToClipboard = { copied.add(it) },
        )

        val range = TerminalSelectionRange(TerminalCellPos(0, 0), TerminalCellPos(1, 20))
        controller.updateSelection(range)
        assertEquals(wrappedText, controller.state.value.selectedText)

        // Copy as one line
        val oneLine = controller.performCopy(CopyMode.COPY_AS_ONE_LINE)
        assertEquals("hello world wrapped onto the next line", oneLine)
        assertEquals(oneLine, copied.last())

        // Clean up & copy
        currentSample = "❯ echo hi\n──────\n> quoted line"
        controller.updateSelection(range)
        val cleaned = controller.performCopy(CopyMode.CLEAN_UP_AND_COPY)
        assertEquals("echo hi quoted line", cleaned)

        // Read Message with HcMessageFormatter
        currentSample = hcPayload
        controller.updateSelection(range)
        controller.openReadMessage()
        assertEquals(TerminalOverlaySheet.READ_MESSAGE, controller.state.value.activeSheet)
        val segments = controller.state.value.readMessageSegments
        assertEquals(1, segments.size)
        val hcSeg = segments.first() as HcDocumentSegment.HcMessage
        assertEquals("Astra (devbox/t3g1)", hcSeg.message.sender)
        assertEquals("Build finished & tests passed.", hcSeg.message.body)
        assertEquals("hc send t3g1", hcSeg.message.reach)

        val copiedMsg = controller.copyReadMessage()
        assertEquals("Build finished & tests passed.", copiedMsg)
    }

    @Test
    fun workspaceControllerPreservesKeyBarInvariantsModifierLocksAndAppearanceUpdates() {
        val bridge = FakeTerminalHostBridge()
        val controller = TerminalWorkspaceController(bridge = bridge, initialTitle = "main")

        // Verify default KeyBar places Ctrl & Alt at MODIFIER_SLOT = 3, includes Space, and pins max 3 right.
        val bar = controller.state.value.keyBarConfig.items()
        assertEquals(KeyBarItem.Modifier(LockableModifier.CONTROL), bar[KeyBarItem.MODIFIER_SLOT])
        assertEquals(KeyBarItem.Modifier(LockableModifier.ALT), bar[KeyBarItem.MODIFIER_SLOT + 1])
        assertTrue(bar.contains(KeyBarItem.Action(TerminalAccessoryAction.SPACE)))
        assertEquals(
            listOf(TerminalAccessoryAction.SWITCHER, TerminalAccessoryAction.VOICE, TerminalAccessoryAction.ENTER),
            controller.state.value.keyBarConfig.normalizedPinned(),
        )

        // Reorder actions preserves Ctrl & Alt at slot 3.
        controller.reorderKeyBarAction(fromIndex = 1, toIndex = 0)
        val reorderedBar = controller.state.value.keyBarConfig.items()
        assertEquals(KeyBarItem.Action(TerminalAccessoryAction.TAB), reorderedBar[0])
        assertEquals(KeyBarItem.Modifier(LockableModifier.CONTROL), reorderedBar[KeyBarItem.MODIFIER_SLOT])
        assertEquals(KeyBarItem.Modifier(LockableModifier.ALT), reorderedBar[KeyBarItem.MODIFIER_SLOT + 1])

        // Modifier lock one-shot + double-tap lock reflected in state.
        controller.tapModifier(LockableModifier.CONTROL, atMs = 100L)
        assertEquals(ModifierHold.ONCE, controller.state.value.modifierHolds[LockableModifier.CONTROL])
        controller.tapModifier(LockableModifier.CONTROL, atMs = 250L)
        assertEquals(ModifierHold.LOCKED, controller.state.value.modifierHolds[LockableModifier.CONTROL])

        // Appearance updates propagate to bridge.
        controller.updateAppearance {
            it.copy(
                palette = TerminalPaletteChoice.NORD,
                fontFamily = TerminalBundledFont.FIRA_CODE,
                fontSize = 15.5,
                cursorStyle = TerminalCursorStyle.BAR,
                cursorBlink = false,
                frameRateMode = TerminalFrameRateMode.HZ_120,
            )
        }
        val applied = bridge.appliedAppearances.lastOrNull()
        assertNotNull(applied)
        assertEquals(TerminalPaletteChoice.NORD, applied!!.first.palette)
        assertEquals(TerminalBundledFont.FIRA_CODE, applied.first.fontFamily)
        assertEquals(15.5, applied.first.fontSize, 0.001)
        assertEquals(TerminalCursorStyle.BAR, applied.first.cursorStyle)
        assertEquals(false, applied.first.cursorBlink)
        assertEquals(TerminalFrameRateMode.HZ_120, applied.first.frameRateMode)
    }
}
