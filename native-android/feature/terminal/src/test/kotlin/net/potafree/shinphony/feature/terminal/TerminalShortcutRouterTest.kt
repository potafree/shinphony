package net.potafree.shinphony.feature.terminal

import android.view.KeyEvent
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostModes
import net.potafree.shinphony.feature.terminal.input.ShortcutContext
import net.potafree.shinphony.feature.terminal.input.ShortcutKeyStroke
import net.potafree.shinphony.feature.terminal.input.TerminalShortcutAction
import net.potafree.shinphony.feature.terminal.input.TerminalShortcutRouter
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class TerminalShortcutRouterTest {

    private val inTerminal = ShortcutContext(inTerminal = true)
    private val outsideTerminal = ShortcutContext(inTerminal = false)

    @Test
    fun all17Section112ChordsMatchViaMetaAndCtrlShiftInsideTerminal() {
        // 1. QuickSwitcher (K)
        assertEquals(
            TerminalShortcutAction.QuickSwitcher,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_K, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.QuickSwitcher,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_K, ctrl = true, shift = true), inTerminal),
        )

        // 2. PreviousSession ([)
        assertEquals(
            TerminalShortcutAction.PreviousSession,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_LEFT_BRACKET, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.PreviousSession,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_LEFT_BRACKET, ctrl = true, shift = true), inTerminal),
        )

        // 3. NewShell (N and T)
        assertEquals(
            TerminalShortcutAction.NewShell,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_N, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.NewShell,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_N, ctrl = true, shift = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.NewShell,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_T, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.NewShell,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_T, ctrl = true, shift = true), inTerminal),
        )

        // 4. SwitchSession (1..9)
        for (digit in 1..9) {
            val keyCode = KeyEvent.KEYCODE_0 + digit
            assertEquals(
                TerminalShortcutAction.SwitchSession(digit),
                TerminalShortcutRouter.route(ShortcutKeyStroke(keyCode, meta = true), inTerminal),
            )
            assertEquals(
                TerminalShortcutAction.SwitchSession(digit),
                TerminalShortcutRouter.route(ShortcutKeyStroke(keyCode, ctrl = true, shift = true), inTerminal),
            )
        }

        // 5. CloseTab (W)
        assertEquals(
            TerminalShortcutAction.CloseTab,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_W, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.CloseTab,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_W, ctrl = true, shift = true), inTerminal),
        )

        // 6. OpenSettings (Comma)
        assertEquals(
            TerminalShortcutAction.OpenSettings,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_COMMA, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.OpenSettings,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_COMMA, ctrl = true, shift = true), inTerminal),
        )

        // 7. Find (F)
        assertEquals(
            TerminalShortcutAction.Find,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_F, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.Find,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_F, ctrl = true, shift = true), inTerminal),
        )

        // 8. FontZoomIn (+ / =)
        assertEquals(
            TerminalShortcutAction.FontZoomIn,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_EQUALS, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.FontZoomIn,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_EQUALS, meta = true, shift = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.FontZoomIn,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_PLUS, ctrl = true, shift = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.FontZoomIn,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_NUMPAD_ADD, ctrl = true, shift = true), inTerminal),
        )

        // 9. FontZoomOut (-)
        assertEquals(
            TerminalShortcutAction.FontZoomOut,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_MINUS, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.FontZoomOut,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_MINUS, ctrl = true, shift = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.FontZoomOut,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_NUMPAD_SUBTRACT, meta = true), inTerminal),
        )

        // 10. FontZoomReset (0)
        assertEquals(
            TerminalShortcutAction.FontZoomReset,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_0, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.FontZoomReset,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_0, ctrl = true, shift = true), inTerminal),
        )

        // 11. Copy (C when selection non-empty)
        val withSelection = ShortcutContext(inTerminal = true, hasSelection = true)
        assertEquals(
            TerminalShortcutAction.Copy,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_C, meta = true), withSelection),
        )
        assertEquals(
            TerminalShortcutAction.Copy,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_C, ctrl = true, shift = true), withSelection),
        )
        assertEquals(
            TerminalShortcutAction.Copy,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_C, ctrl = true), withSelection),
        )
        assertNull(
            "Copy must return null when selection is empty so SIGINT 0x03 reaches PTY",
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_C, ctrl = true), inTerminal),
        )
        assertNull(
            "Meta+C with empty selection returns null",
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_C, meta = true), inTerminal),
        )

        // 12. Paste (Ctrl+Shift+V / Meta+V)
        assertEquals(
            TerminalShortcutAction.Paste,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_V, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.Paste,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_V, ctrl = true, shift = true), inTerminal),
        )

        // 13. SelectAll (Ctrl+Shift+A / Meta+A)
        assertEquals(
            TerminalShortcutAction.SelectAll,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_A, meta = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.SelectAll,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_A, ctrl = true, shift = true), inTerminal),
        )

        // 14. HostMonitor (Ctrl/Meta + Shift + I)
        assertEquals(
            TerminalShortcutAction.HostMonitor,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_I, meta = true, shift = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.HostMonitor,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_I, ctrl = true, shift = true), inTerminal),
        )

        // 15. Helpers (Ctrl/Meta + Shift + H)
        assertEquals(
            TerminalShortcutAction.Helpers,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_H, meta = true, shift = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.Helpers,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_H, ctrl = true, shift = true), inTerminal),
        )
        assertNull(
            "Helpers shortcut only fires when session has helpers",
            TerminalShortcutRouter.route(
                ShortcutKeyStroke(KeyEvent.KEYCODE_H, meta = true, shift = true),
                ShortcutContext(inTerminal = true, hasHelpers = false),
            ),
        )

        // 16. ParentSession (Ctrl/Meta + Alt + Up)
        assertEquals(
            TerminalShortcutAction.ParentSession,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_DPAD_UP, meta = true, alt = true), inTerminal),
        )
        assertEquals(
            TerminalShortcutAction.ParentSession,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_DPAD_UP, ctrl = true, alt = true), inTerminal),
        )
        assertNull(
            "ParentSession only fires when session has a parent breadcrumb",
            TerminalShortcutRouter.route(
                ShortcutKeyStroke(KeyEvent.KEYCODE_DPAD_UP, meta = true, alt = true),
                ShortcutContext(inTerminal = true, hasParentSession = false),
            ),
        )

        // 17. DismissOverlay (Esc only when overlay active)
        assertEquals(
            TerminalShortcutAction.DismissOverlay,
            TerminalShortcutRouter.route(
                ShortcutKeyStroke(KeyEvent.KEYCODE_ESCAPE),
                ShortcutContext(inTerminal = true, hasActiveOverlay = true),
            ),
        )
        assertNull(
            "Esc with no active overlay must forward to PTY",
            TerminalShortcutRouter.route(
                ShortcutKeyStroke(KeyEvent.KEYCODE_ESCAPE),
                ShortcutContext(inTerminal = true, hasActiveOverlay = false),
            ),
        )
    }

    @Test
    fun shellSafeRuleNeverSwallowsBareControlChordsInsideTerminal() {
        val shellReserved = listOf(
            KeyEvent.KEYCODE_A,
            KeyEvent.KEYCODE_C,
            KeyEvent.KEYCODE_D,
            KeyEvent.KEYCODE_F,
            KeyEvent.KEYCODE_K,
            KeyEvent.KEYCODE_L,
            KeyEvent.KEYCODE_N,
            KeyEvent.KEYCODE_R,
            KeyEvent.KEYCODE_T,
            KeyEvent.KEYCODE_V,
            KeyEvent.KEYCODE_W,
            KeyEvent.KEYCODE_Z,
            KeyEvent.KEYCODE_LEFT_BRACKET,
            KeyEvent.KEYCODE_I,
            KeyEvent.KEYCODE_H,
        )
        for (keyCode in shellReserved) {
            assertNull(
                "Bare Ctrl+keyCode($keyCode) inside Terminal must return null to reach PTY",
                TerminalShortcutRouter.route(ShortcutKeyStroke(keyCode, ctrl = true), inTerminal),
            )
        }
    }

    @Test
    fun outsideTerminalAllowsBareCtrlAndMetaShortcuts() {
        assertEquals(
            TerminalShortcutAction.QuickSwitcher,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_K, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.QuickSwitcher,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_K, meta = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.NewShell,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_N, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.NewShell,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_T, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.CloseTab,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_W, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.OpenSettings,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_COMMA, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.Find,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_F, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.Paste,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_V, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.SelectAll,
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_A, ctrl = true), outsideTerminal),
        )
        assertEquals(
            TerminalShortcutAction.SwitchSession(3),
            TerminalShortcutRouter.route(ShortcutKeyStroke(KeyEvent.KEYCODE_3, ctrl = true), outsideTerminal),
        )
    }

    @Test
    fun dispatchPasteFlowsThroughPasteSafetyAndZoomUpdatesAppearance() {
        val bridge = FakeTerminalHostBridge(
            modes = TerminalHostModes(bracketedPaste = false),
        )
        val controller = TerminalWorkspaceController(
            bridge = bridge,
            initialTitle = "dev",
            initialAppearance = TerminalAppearance(fontSize = 13.0),
        )

        // Multi-line unbracketed paste must trigger PasteSafety confirmation, never send raw!
        assertTrue(
            TerminalShortcutRouter.dispatchTerminalAction(
                action = TerminalShortcutAction.Paste,
                controller = controller,
                clipboardText = "rm -rf /tmp/foo\necho done",
            ),
        )
        assertEquals("", bridge.sentUtf8())
        assertNotNull(controller.state.value.pendingPaste)

        // DismissOverlay clears pending paste cleanly.
        assertTrue(
            TerminalShortcutRouter.dispatchTerminalAction(
                action = TerminalShortcutAction.DismissOverlay,
                controller = controller,
            ),
        )
        assertNull(controller.state.value.pendingPaste)

        // Font zoom in / out / reset
        assertTrue(TerminalShortcutRouter.dispatchTerminalAction(TerminalShortcutAction.FontZoomIn, controller))
        assertEquals(13.5, controller.state.value.appearance.fontSize, 0.001)

        assertTrue(TerminalShortcutRouter.dispatchTerminalAction(TerminalShortcutAction.FontZoomOut, controller))
        assertEquals(13.0, controller.state.value.appearance.fontSize, 0.001)

        controller.updateAppearance { it.copy(fontSize = 18.0) }
        assertTrue(TerminalShortcutRouter.dispatchTerminalAction(TerminalShortcutAction.FontZoomReset, controller))
        assertEquals(TerminalAppearance.DEFAULT_FONT_SIZE, controller.state.value.appearance.fontSize, 0.001)
    }
}
