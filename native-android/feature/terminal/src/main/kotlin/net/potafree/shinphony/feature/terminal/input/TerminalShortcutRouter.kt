package net.potafree.shinphony.feature.terminal.input

import android.view.KeyEvent
import net.potafree.shinphony.core.models.terminal.CopyMode
import net.potafree.shinphony.core.models.terminal.TerminalAppearance
import net.potafree.shinphony.feature.terminal.ui.TerminalOverlaySheet
import net.potafree.shinphony.feature.terminal.ui.TerminalWorkspaceController

/**
 * All 17 hardware-keyboard shortcuts specified in INTERACTION_MAP.md Section 11.2.
 */
sealed interface TerminalShortcutAction {
    data object QuickSwitcher : TerminalShortcutAction
    data object PreviousSession : TerminalShortcutAction
    data object NewShell : TerminalShortcutAction
    data class SwitchSession(val index: Int) : TerminalShortcutAction
    data object CloseTab : TerminalShortcutAction
    data object OpenSettings : TerminalShortcutAction
    data object Find : TerminalShortcutAction
    data object FontZoomIn : TerminalShortcutAction
    data object FontZoomOut : TerminalShortcutAction
    data object FontZoomReset : TerminalShortcutAction
    data object Copy : TerminalShortcutAction
    data object Paste : TerminalShortcutAction
    data object SelectAll : TerminalShortcutAction
    data object HostMonitor : TerminalShortcutAction
    data object Helpers : TerminalShortcutAction
    data object ParentSession : TerminalShortcutAction
    data object DismissOverlay : TerminalShortcutAction
}

/**
 * Platform-neutral key chord representation for deterministic unit testing and key routing.
 */
data class ShortcutKeyStroke(
    val keyCode: Int,
    val ctrl: Boolean = false,
    val meta: Boolean = false,
    val shift: Boolean = false,
    val alt: Boolean = false,
) {
    companion object {
        fun fromKeyEvent(event: KeyEvent): ShortcutKeyStroke = ShortcutKeyStroke(
            keyCode = event.keyCode,
            ctrl = event.isCtrlPressed,
            meta = event.isMetaPressed,
            shift = event.isShiftPressed,
            alt = event.isAltPressed,
        )
    }
}

/**
 * Focus and UI state governing shell-safe chord matching.
 */
data class ShortcutContext(
    val inTerminal: Boolean = true,
    val hasSelection: Boolean = false,
    val hasActiveOverlay: Boolean = false,
    val hasHelpers: Boolean = true,
    val hasParentSession: Boolean = true,
)

/**
 * Pure, shell-safe hardware keyboard shortcut router covering all 17 Section 11.2 chords.
 *
 * Shell-safety contract inside Terminal (`inTerminal == true`):
 * - NEVER swallows bare `Ctrl+A/C/D/F/K/L/N/R/T/V/W/Z` (or bare `Ctrl+[/I/H/-`).
 * - Bare `Ctrl+C` copies ONLY when `hasSelection == true`; otherwise returns `null` so `0x03` reaches PTY.
 * - App shortcuts inside Terminal match `Meta+<key>` OR `Ctrl+Shift+<key>`.
 * - Outside Terminal (`inTerminal == false`), `Ctrl+<key>` OR `Meta+<key>` matches.
 */
object TerminalShortcutRouter {

    fun route(event: KeyEvent, context: ShortcutContext): TerminalShortcutAction? {
        if (event.action != KeyEvent.ACTION_DOWN) return null
        if (isStandaloneModifier(event.keyCode)) return null
        return route(ShortcutKeyStroke.fromKeyEvent(event), context)
    }

    fun route(stroke: ShortcutKeyStroke, context: ShortcutContext): TerminalShortcutAction? {
        val keyCode = stroke.keyCode
        val ctrl = stroke.ctrl
        val meta = stroke.meta
        val shift = stroke.shift
        val alt = stroke.alt

        // 17. DismissOverlay (Esc without modifiers, only when an overlay/sheet/rail is active)
        if (keyCode == KeyEvent.KEYCODE_ESCAPE) {
            return if (!ctrl && !meta && !alt && !shift && context.hasActiveOverlay) {
                TerminalShortcutAction.DismissOverlay
            } else {
                null
            }
        }

        // 16. ParentSession (Ctrl/Meta + Alt + Up)
        if (keyCode == KeyEvent.KEYCODE_DPAD_UP) {
            val hasPrimary = (meta && !ctrl) || (ctrl && !meta)
            return if (hasPrimary && alt && !shift && context.hasParentSession) {
                TerminalShortcutAction.ParentSession
            } else {
                null
            }
        }

        // All remaining shortcuts never use Alt.
        if (alt) return null

        // 14. HostMonitor (Ctrl/Meta + Shift + I) — bare Ctrl+I is Tab (0x09)
        if (keyCode == KeyEvent.KEYCODE_I) {
            val hasPrimaryShift = ((meta && !ctrl) || (ctrl && !meta)) && shift
            return if (hasPrimaryShift) TerminalShortcutAction.HostMonitor else null
        }

        // 15. Helpers (Ctrl/Meta + Shift + H) — bare Ctrl+H is Backspace (0x08)
        if (keyCode == KeyEvent.KEYCODE_H) {
            val hasPrimaryShift = ((meta && !ctrl) || (ctrl && !meta)) && shift
            return if (hasPrimaryShift && context.hasHelpers) TerminalShortcutAction.Helpers else null
        }

        // 11. Copy (C when selection non-empty; bare Ctrl+C with empty selection MUST return null for 0x03 SIGINT)
        if (keyCode == KeyEvent.KEYCODE_C) {
            if (!context.hasSelection) return null
            val matchesCopy = when {
                meta && !ctrl -> true
                ctrl && !meta -> true // inside terminal: both Ctrl+Shift+C and bare Ctrl+C copy ONLY when selection non-empty
                else -> false
            }
            return if (matchesCopy) TerminalShortcutAction.Copy else null
        }

        // 12. Paste (Meta+V, Meta+Shift+V, Ctrl+Shift+V inside Terminal; bare Ctrl+V allowed only outside Terminal)
        if (keyCode == KeyEvent.KEYCODE_V) {
            return if (matchesMetaOrCtrlShiftOrOutsideCtrl(ctrl, meta, shift, context.inTerminal, allowMetaShift = true)) {
                TerminalShortcutAction.Paste
            } else {
                null
            }
        }

        // 13. SelectAll (Meta+A, Meta+Shift+A, Ctrl+Shift+A inside Terminal; bare Ctrl+A allowed only outside Terminal)
        if (keyCode == KeyEvent.KEYCODE_A) {
            return if (matchesMetaOrCtrlShiftOrOutsideCtrl(ctrl, meta, shift, context.inTerminal, allowMetaShift = true)) {
                TerminalShortcutAction.SelectAll
            } else {
                null
            }
        }

        // 8. FontZoomIn (+ / = / Numpad + — note Shift is naturally held for '+' on US keyboards)
        if (keyCode == KeyEvent.KEYCODE_EQUALS || keyCode == KeyEvent.KEYCODE_PLUS || keyCode == KeyEvent.KEYCODE_NUMPAD_ADD) {
            val matchesZoomIn = if (context.inTerminal) {
                (meta && !ctrl) || (ctrl && shift && !meta)
            } else {
                (meta && !ctrl) || (ctrl && !meta)
            }
            return if (matchesZoomIn) TerminalShortcutAction.FontZoomIn else null
        }

        // 9. FontZoomOut (- / Numpad -)
        if (keyCode == KeyEvent.KEYCODE_MINUS || keyCode == KeyEvent.KEYCODE_NUMPAD_SUBTRACT) {
            return if (matchesStandardAppChord(ctrl, meta, shift, context.inTerminal)) {
                TerminalShortcutAction.FontZoomOut
            } else {
                null
            }
        }

        // 10. FontZoomReset (0 / Numpad 0)
        if (keyCode == KeyEvent.KEYCODE_0 || keyCode == KeyEvent.KEYCODE_NUMPAD_0) {
            return if (matchesStandardAppChord(ctrl, meta, shift, context.inTerminal)) {
                TerminalShortcutAction.FontZoomReset
            } else {
                null
            }
        }

        // 4. SwitchSession (1..9)
        if (keyCode in KeyEvent.KEYCODE_1..KeyEvent.KEYCODE_9) {
            return if (matchesStandardAppChord(ctrl, meta, shift, context.inTerminal)) {
                TerminalShortcutAction.SwitchSession(keyCode - KeyEvent.KEYCODE_0)
            } else {
                null
            }
        }

        // Remaining single-key app shortcuts
        if (!matchesStandardAppChord(ctrl, meta, shift, context.inTerminal)) {
            return null
        }

        return when (keyCode) {
            KeyEvent.KEYCODE_K -> TerminalShortcutAction.QuickSwitcher
            KeyEvent.KEYCODE_LEFT_BRACKET -> TerminalShortcutAction.PreviousSession
            KeyEvent.KEYCODE_N, KeyEvent.KEYCODE_T -> TerminalShortcutAction.NewShell
            KeyEvent.KEYCODE_W -> TerminalShortcutAction.CloseTab
            KeyEvent.KEYCODE_COMMA -> TerminalShortcutAction.OpenSettings
            KeyEvent.KEYCODE_F -> TerminalShortcutAction.Find
            else -> null
        }
    }

    /**
     * Dispatches terminal-owned shortcut actions directly against [TerminalWorkspaceController],
     * routing Paste strictly through [TerminalWorkspaceController.requestPaste] (`PasteSafety`).
     * Returns `true` if handled locally.
     */
    fun dispatchTerminalAction(
        action: TerminalShortcutAction,
        controller: TerminalWorkspaceController,
        clipboardText: String? = null,
    ): Boolean = when (action) {
        TerminalShortcutAction.Copy -> {
            if (controller.state.value.selectionRange != null) {
                controller.performCopy(CopyMode.COPY)
                true
            } else {
                false
            }
        }
        TerminalShortcutAction.Paste -> {
            clipboardText?.let { controller.requestPaste(it) }
            true
        }
        TerminalShortcutAction.FontZoomIn -> {
            controller.updateAppearance { it.copy(fontSize = it.fontSize + TerminalAppearance.FONT_SIZE_STEP) }
            true
        }
        TerminalShortcutAction.FontZoomOut -> {
            controller.updateAppearance { it.copy(fontSize = it.fontSize - TerminalAppearance.FONT_SIZE_STEP) }
            true
        }
        TerminalShortcutAction.FontZoomReset -> {
            controller.updateAppearance { it.copy(fontSize = TerminalAppearance.DEFAULT_FONT_SIZE) }
            true
        }
        TerminalShortcutAction.DismissOverlay -> {
            val current = controller.state.value
            when {
                current.pendingPaste != null -> {
                    controller.dismissPendingPaste()
                    true
                }
                current.activeLink != null -> {
                    controller.dismissLinkActions()
                    true
                }
                current.activeSheet != TerminalOverlaySheet.NONE -> {
                    controller.dismissSheet()
                    true
                }
                current.needsYouAlert != null -> {
                    controller.dismissNeedsYouAlert()
                    true
                }
                current.selectionRange != null -> {
                    controller.updateSelection(null)
                    true
                }
                else -> false
            }
        }
        else -> false
    }

    private fun matchesStandardAppChord(
        ctrl: Boolean,
        meta: Boolean,
        shift: Boolean,
        inTerminal: Boolean,
    ): Boolean = if (inTerminal) {
        (meta && !ctrl && !shift) || (ctrl && shift && !meta)
    } else {
        (meta && !ctrl && !shift) || (ctrl && !meta && !shift) || (ctrl && shift && !meta)
    }

    private fun matchesMetaOrCtrlShiftOrOutsideCtrl(
        ctrl: Boolean,
        meta: Boolean,
        shift: Boolean,
        inTerminal: Boolean,
        allowMetaShift: Boolean,
    ): Boolean = if (inTerminal) {
        val metaOk = meta && !ctrl && (!shift || allowMetaShift)
        val ctrlShiftOk = ctrl && shift && !meta
        metaOk || ctrlShiftOk
    } else {
        (meta && !ctrl) || (ctrl && !meta)
    }

    private fun isStandaloneModifier(keyCode: Int): Boolean = when (keyCode) {
        KeyEvent.KEYCODE_CTRL_LEFT,
        KeyEvent.KEYCODE_CTRL_RIGHT,
        KeyEvent.KEYCODE_ALT_LEFT,
        KeyEvent.KEYCODE_ALT_RIGHT,
        KeyEvent.KEYCODE_SHIFT_LEFT,
        KeyEvent.KEYCODE_SHIFT_RIGHT,
        KeyEvent.KEYCODE_META_LEFT,
        KeyEvent.KEYCODE_META_RIGHT,
        KeyEvent.KEYCODE_CAPS_LOCK,
        KeyEvent.KEYCODE_NUM_LOCK,
        KeyEvent.KEYCODE_SCROLL_LOCK,
        -> true
        else -> false
    }
}
