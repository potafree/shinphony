package net.potafree.shinphony.feature.terminal

import android.content.Context
import android.view.KeyEvent
import android.os.SystemClock
import android.view.MotionEvent
import android.view.inputmethod.EditorInfo
import androidx.test.core.app.ApplicationProvider
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierHold
import net.potafree.shinphony.core.models.terminal.ModifierLock
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.InputMode
import net.potafree.shinphony.feature.terminal.input.PendingPasteConfirmation
import net.potafree.shinphony.feature.terminal.input.TerminalInputConnection
import net.potafree.shinphony.feature.terminal.input.TerminalInputView
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class TerminalInputConnectionTest {

    private val context: Context get() = ApplicationProvider.getApplicationContext()

    @Test
    fun cjkComposingHoldsPreviewUntilCommitAndUpdatesCursorAnchor() {
        val bridge = FakeTerminalHostBridge()
        val view = TerminalInputView(context).apply { bindBridge(bridge) }
        var anchorUpdates = 0
        val ic = TerminalInputConnection(
            targetView = view,
            bridge = bridge,
            inputModeProvider = { InputMode.COMPOSING },
            onCursorAnchorUpdate = { anchorUpdates++ },
        )

        assertTrue(ic.setComposingText("nihao", 1))
        assertEquals("nihao", ic.currentComposingText())
        assertEquals("", bridge.sentUtf8())
        assertEquals(listOf("nihao"), bridge.composingHistory)
        assertTrue(anchorUpdates >= 1)

        assertTrue(ic.commitText("你好", 1))
        assertEquals("", ic.currentComposingText())
        assertEquals("你好", bridge.sentUtf8())
        assertEquals("", bridge.composingHistory.last())
    }

    @Test
    fun finishComposingTextCommitsActiveCompositionAndDirectModeSendsImmediately() {
        val bridge = FakeTerminalHostBridge()
        val view = TerminalInputView(context).apply { bindBridge(bridge) }
        var mode = InputMode.COMPOSING
        val ic = TerminalInputConnection(
            targetView = view,
            bridge = bridge,
            inputModeProvider = { mode },
        )

        ic.setComposingText("東京", 1)
        assertEquals("", bridge.sentUtf8())
        assertTrue(ic.finishComposingText())
        assertEquals("東京", bridge.sentUtf8())
        assertEquals("", ic.currentComposingText())

        mode = InputMode.DIRECT
        ic.setComposingText("ls", 1)
        assertEquals("東京ls", bridge.sentUtf8())
        assertEquals("", ic.currentComposingText())
    }

    @Test
    fun deleteSurroundingTextTrimsComposingFirstThenSendsBackspaceToPty() {
        val bridge = FakeTerminalHostBridge()
        val view = TerminalInputView(context).apply { bindBridge(bridge) }
        val ic = TerminalInputConnection(targetView = view, bridge = bridge)

        ic.setComposingText("ab", 1)
        assertTrue(ic.deleteSurroundingText(1, 0))
        assertEquals("a", ic.currentComposingText())
        assertEquals("", bridge.sentUtf8())

        // Delete 2 chars when only 1 composing char remains -> clears composing + sends 1 DEL (0x7f).
        assertTrue(ic.deleteSurroundingText(2, 0))
        assertEquals("", ic.currentComposingText())
        assertEquals("\u007f", bridge.sentUtf8())

        // Plain backspace when not composing.
        assertTrue(ic.deleteSurroundingText(2, 0))
        assertEquals("\u007f\u007f\u007f", bridge.sentUtf8())
    }

    @Test
    fun hardwareKeyboardChordsAndArrowsEncodeViaTerminalKeyEncoder() {
        val bridge = FakeTerminalHostBridge()
        val view = TerminalInputView(context).apply { bindBridge(bridge) }
        val ic = TerminalInputConnection(targetView = view, bridge = bridge)

        // Hardware Ctrl+C
        ic.sendKeyEvent(KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_C, 0, KeyEvent.META_CTRL_ON))
        // Hardware Alt+B
        ic.sendKeyEvent(KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_B, 0, KeyEvent.META_ALT_ON))
        // Hardware Shift+Tab
        ic.sendKeyEvent(KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_TAB, 0, KeyEvent.META_SHIFT_ON))
        // Hardware Ctrl+ArrowRight
        ic.sendKeyEvent(KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_RIGHT, 0, KeyEvent.META_CTRL_ON))
        // Application cursor ArrowUp
        bridge.modes = TerminalHostModes(applicationCursor = true)
        ic.sendKeyEvent(KeyEvent(0L, 0L, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_DPAD_UP, 0, 0))

        assertEquals("\u0003\u001bb\u001b[Z\u001b[1;5C\u001bOA", bridge.sentUtf8())
    }

    @Test
    fun modifierLockAppliesOneShotAndLockedStatesAcrossCommits() {
        val bridge = FakeTerminalHostBridge()
        val lock = ModifierLock()
        val view = TerminalInputView(context).apply { bindBridge(bridge) }
        var stateNotifications = 0
        val ic = TerminalInputConnection(
            targetView = view,
            bridge = bridge,
            modifierLock = lock,
            onModifierStateChanged = { stateNotifications++ },
        )

        // One-shot Ctrl + 'c' -> 0x03, then Ctrl resets to OFF.
        lock.tap(LockableModifier.CONTROL, atMs = 100L)
        assertEquals(ModifierHold.ONCE, lock.holdOf(LockableModifier.CONTROL))
        ic.commitText("c", 1)
        assertEquals(ModifierHold.OFF, lock.holdOf(LockableModifier.CONTROL))
        ic.commitText("c", 1)

        // Double-tap Alt -> LOCKED, applies to multiple keys until cleared.
        lock.tap(LockableModifier.ALT, atMs = 500L)
        lock.tap(LockableModifier.ALT, atMs = 700L)
        assertEquals(ModifierHold.LOCKED, lock.holdOf(LockableModifier.ALT))
        ic.commitText("b", 1)
        ic.commitText("f", 1)
        assertEquals(ModifierHold.LOCKED, lock.holdOf(LockableModifier.ALT))

        assertEquals("\u0003c\u001bb\u001bf", bridge.sentUtf8())
        assertTrue(stateNotifications >= 3)
    }

    @Test
    fun pasteSafetyTriggersConfirmationForUnbracketedMultilineAndWrapsBracketedPaste() {
        val bridge = FakeTerminalHostBridge(modes = TerminalHostModes(bracketedPaste = false))
        val view = TerminalInputView(context).apply { bindBridge(bridge) }
        val pending = mutableListOf<PendingPasteConfirmation>()
        val ic = TerminalInputConnection(
            targetView = view,
            bridge = bridge,
            onPasteRequested = { pending.add(it) },
        )

        // Single-line safe paste sends immediately.
        ic.requestPaste("echo ok")
        assertEquals("echo ok", bridge.sentUtf8())
        assertTrue(pending.isEmpty())

        // Multiline unbracketed paste must NOT write to PTY before user confirmation.
        val multiline = "echo line1\nrm -rf /tmp/demo"
        ic.requestPaste(multiline)
        assertEquals("echo ok", bridge.sentUtf8())
        assertEquals(1, pending.size)
        assertEquals(2, pending.first().lineCount)

        // After user confirms, CR-normalized text is sent.
        ic.confirmPaste(multiline)
        assertEquals("echo okecho line1\rrm -rf /tmp/demo", bridge.sentUtf8())

        // Bracketed paste wraps in 200~/201~ and strips embedded markers.
        bridge.sentBytes.clear()
        bridge.modes = TerminalHostModes(bracketedPaste = true)
        ic.requestPaste("line1\n\u001b[201~injected")
        assertEquals("\u001b[200~line1\ninjected\u001b[201~", bridge.sentUtf8())
    }

    @Test
    fun terminalInputViewCreatesInputConnectionWithConfiguredEditorInfo() {
        val bridge = FakeTerminalHostBridge()
        val view = TerminalInputView(context).apply {
            bindBridge(bridge)
            inputMode = InputMode.COMPOSING
        }
        val editorInfo = EditorInfo()
        val connection = view.onCreateInputConnection(editorInfo)
        assertNotNull(connection)
        assertTrue((editorInfo.imeOptions and EditorInfo.IME_FLAG_NO_EXTRACT_UI) != 0)
    }

    @Test
    fun singleTapRequestsSoftInputAndModeToggleFlushesAndRestartsIme() {
        val bridge = FakeTerminalHostBridge()
        var showSoftInputCalls = 0
        var restartInputCalls = 0
        val view = TerminalInputView(context).apply {
            bindBridge(bridge)
            showSoftInputHandler = {
                showSoftInputCalls++
                true
            }
            restartInputHandler = { restartInputCalls++ }
        }
        val ic = view.onCreateInputConnection(EditorInfo()) as TerminalInputConnection

        val now = SystemClock.uptimeMillis()
        val down = MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, 50f, 50f, 0)
        val up = MotionEvent.obtain(now, now + 40L, MotionEvent.ACTION_UP, 50f, 50f, 0)
        try {
            view.onTouchEvent(down)
            view.onTouchEvent(up)
        } finally {
            down.recycle()
            up.recycle()
        }
        assertEquals("Single tap must invoke showSoftInput", 1, showSoftInputCalls)

        ic.setComposingText("中文", 1)
        assertEquals("", bridge.sentUtf8())

        view.inputMode = InputMode.DIRECT
        assertEquals("Toggling inputMode must flush composing text", "中文", bridge.sentUtf8())
        assertEquals("Toggling inputMode must restart IME", 1, restartInputCalls)

        // Setting the same mode again should not spuriously restart IME.
        view.inputMode = InputMode.DIRECT
        assertEquals(1, restartInputCalls)
    }

    @Test
    fun sharedModifierLockConnectsWorkspaceControllerCtrlTapToInputConnectionCommit() {
        val bridge = FakeTerminalHostBridge()
        val controller = TerminalWorkspaceController(bridge = bridge)
        val view = TerminalInputView(context).apply {
            bindBridge(bridge, sharedModifierLock = controller.modifierLock)
            onModifierStateChanged = { controller.syncModifierHolds() }
        }
        val ic = view.onCreateInputConnection(EditorInfo()) as TerminalInputConnection

        controller.tapModifier(LockableModifier.CONTROL, atMs = 100L)
        assertEquals(ModifierHold.ONCE, controller.state.value.modifierHolds[LockableModifier.CONTROL])

        assertTrue(ic.commitText("c", 1))
        assertEquals("\u0003", bridge.sentUtf8())
        assertEquals(ModifierHold.OFF, controller.state.value.modifierHolds[LockableModifier.CONTROL])
    }
}
