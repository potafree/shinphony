package net.potafree.shinphony.feature.terminal.input

import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import net.potafree.shinphony.core.models.terminal.LockableModifier
import net.potafree.shinphony.core.models.terminal.ModifierLock
import net.potafree.shinphony.core.models.terminal.PasteDecision
import net.potafree.shinphony.core.models.terminal.PasteSafety
import net.potafree.shinphony.core.models.terminal.TerminalKey
import net.potafree.shinphony.core.models.terminal.TerminalKeyEncoder
import net.potafree.shinphony.core.models.terminal.TerminalShortcutModifiers
import net.potafree.shinphony.feature.terminal.bridge.TerminalHostBridge

class TerminalInputConnection(
    targetView: View,
    private val bridge: TerminalHostBridge,
    private val modifierLock: ModifierLock = ModifierLock(),
    private val inputModeProvider: () -> InputMode = { InputMode.COMPOSING },
    private val onComposingChanged: (String) -> Unit = {},
    private val onModifierStateChanged: () -> Unit = {},
    private val onPasteRequested: (PendingPasteConfirmation) -> Unit = {},
    private val onCursorAnchorUpdate: () -> Unit = {},
    private val onInputDispatched: () -> Unit = {},
) : BaseInputConnection(targetView, true) {

    private var composingBuffer: String = ""

    fun currentComposingText(): String = composingBuffer

    override fun setComposingText(text: CharSequence?, newCursorPosition: Int): Boolean {
        val value = text?.toString().orEmpty()
        if (inputModeProvider() == InputMode.DIRECT) {
            clearComposingState()
            if (value.isNotEmpty()) {
                sendCommittedText(value)
            }
            onCursorAnchorUpdate()
            return true
        }
        composingBuffer = value
        bridge.setComposingText(composingBuffer)
        onComposingChanged(composingBuffer)
        onCursorAnchorUpdate()
        return true
    }

    override fun finishComposingText(): Boolean {
        if (composingBuffer.isNotEmpty()) {
            val committed = composingBuffer
            clearComposingState()
            sendCommittedText(committed)
            onCursorAnchorUpdate()
        }
        return true
    }

    override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
        val value = text?.toString().orEmpty()
        if (composingBuffer.isNotEmpty()) {
            clearComposingState()
        }
        if (value.isNotEmpty()) {
            sendCommittedText(value)
        }
        onCursorAnchorUpdate()
        return true
    }

    override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
        var remaining = beforeLength.coerceAtLeast(0)
        if (remaining == 0) return true
        if (composingBuffer.isNotEmpty()) {
            val drop = minOf(remaining, composingBuffer.length)
            composingBuffer = composingBuffer.dropLast(drop)
            remaining -= drop
            bridge.setComposingText(composingBuffer)
            onComposingChanged(composingBuffer)
            onCursorAnchorUpdate()
        }
        if (remaining > 0) {
            val firstModifiers = consumeModifierLock()
            val firstBytes = TerminalKeyEncoder.encodeBytes(TerminalKey.Backspace, firstModifiers)
            if (firstBytes.isNotEmpty()) {
                onInputDispatched()
                bridge.sendInput(firstBytes)
            }
            if (remaining > 1) {
                val plainBackspace = TerminalKeyEncoder.encodeBytes(TerminalKey.Backspace)
                repeat(remaining - 1) {
                    onInputDispatched()
                    bridge.sendInput(plainBackspace)
                }
            }
        }
        return true
    }

    override fun sendKeyEvent(event: KeyEvent?): Boolean {
        if (event == null) return false
        return handleKeyEvent(event)
    }

    fun handleKeyEvent(event: KeyEvent): Boolean {
        if (isStandaloneModifierKey(event.keyCode)) return false
        if (event.action == KeyEvent.ACTION_UP) {
            return mapTerminalKey(event, hasModifiers = false) != null
        }
        if (event.action != KeyEvent.ACTION_DOWN) return false

        if (event.keyCode == KeyEvent.KEYCODE_DEL && composingBuffer.isNotEmpty()) {
            return deleteSurroundingText(1, 0)
        }

        val hwCtrl = event.isCtrlPressed
        val hwAlt = event.isAltPressed
        val hwShift = event.isShiftPressed
        val hwMeta = event.isMetaPressed
        val lockHadModifiers = !modifierLock.isEmpty
        val hasAnyModifier = hwCtrl || hwAlt || hwShift || hwMeta || lockHadModifiers

        val terminalKey = mapTerminalKey(event, hasModifiers = hasAnyModifier) ?: return false
        val held = consumeModifierLock()
        val modifiers = TerminalShortcutModifiers(
            control = hwCtrl || held.control,
            alt = hwAlt || held.alt,
            shift = hwShift,
            meta = hwMeta,
        )

        if (composingBuffer.isNotEmpty()) {
            clearComposingState()
        }
        val bytes = TerminalKeyEncoder.encodeBytes(
            key = terminalKey,
            modifiers = modifiers,
            applicationCursor = bridge.currentModes().applicationCursor,
        )
        if (bytes.isNotEmpty()) {
            onInputDispatched()
            bridge.sendInput(bytes)
            onCursorAnchorUpdate()
            return true
        }
        return false
    }

    fun requestPaste(text: String) {
        val bracketed = bridge.currentModes().bracketedPaste
        when (PasteSafety.decide(text, bracketed)) {
            PasteDecision.EMPTY -> return
            PasteDecision.SEND -> {
                val encoded = PasteSafety.encodeBytes(text, bracketed)
                if (encoded.isNotEmpty()) {
                    bridge.sendInput(encoded)
                }
            }
            PasteDecision.NEEDS_CONFIRMATION -> {
                onPasteRequested(PendingPasteConfirmation.from(text))
            }
        }
    }

    fun confirmPaste(text: String) {
        if (text.isEmpty()) return
        val bracketed = bridge.currentModes().bracketedPaste
        val encoded = PasteSafety.encodeBytes(text, bracketed)
        if (encoded.isNotEmpty()) {
            bridge.sendInput(encoded)
        }
    }

    private fun sendCommittedText(text: String) {
        val modifiers = consumeModifierLock()
        val bytes = TerminalKeyEncoder.encodeBytes(
            key = TerminalKey.Text(text),
            modifiers = modifiers,
            applicationCursor = bridge.currentModes().applicationCursor,
        )
        if (bytes.isNotEmpty()) {
            onInputDispatched()
            bridge.sendInput(bytes)
        }
    }

    private fun consumeModifierLock(): TerminalShortcutModifiers {
        val hadAny = !modifierLock.isEmpty
        val held = modifierLock.consume()
        if (hadAny) {
            onModifierStateChanged()
        }
        return TerminalShortcutModifiers(
            control = LockableModifier.CONTROL in held,
            alt = LockableModifier.ALT in held,
        )
    }

    private fun clearComposingState() {
        if (composingBuffer.isNotEmpty()) {
            composingBuffer = ""
            bridge.setComposingText("")
            onComposingChanged("")
        }
    }

    private fun isStandaloneModifierKey(keyCode: Int): Boolean = when (keyCode) {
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

    private fun mapTerminalKey(event: KeyEvent, hasModifiers: Boolean): TerminalKey? = when (event.keyCode) {
        KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> TerminalKey.Enter
        KeyEvent.KEYCODE_DEL -> TerminalKey.Backspace
        KeyEvent.KEYCODE_FORWARD_DEL -> TerminalKey.Delete
        KeyEvent.KEYCODE_TAB -> TerminalKey.Tab
        KeyEvent.KEYCODE_ESCAPE -> TerminalKey.Escape
        KeyEvent.KEYCODE_SPACE -> TerminalKey.Space
        KeyEvent.KEYCODE_DPAD_UP -> TerminalKey.ArrowUp
        KeyEvent.KEYCODE_DPAD_DOWN -> TerminalKey.ArrowDown
        KeyEvent.KEYCODE_DPAD_LEFT -> TerminalKey.ArrowLeft
        KeyEvent.KEYCODE_DPAD_RIGHT -> TerminalKey.ArrowRight
        KeyEvent.KEYCODE_MOVE_HOME -> TerminalKey.Home
        KeyEvent.KEYCODE_MOVE_END -> TerminalKey.End
        KeyEvent.KEYCODE_INSERT -> TerminalKey.Insert
        KeyEvent.KEYCODE_PAGE_UP -> TerminalKey.PageUp
        KeyEvent.KEYCODE_PAGE_DOWN -> TerminalKey.PageDown
        in KeyEvent.KEYCODE_F1..KeyEvent.KEYCODE_F12 ->
            TerminalKey.Function(event.keyCode - KeyEvent.KEYCODE_F1 + 1)
        else -> {
            val baseChar = keyCodeToBaseChar(event.keyCode, shift = event.isShiftPressed && !hasModifiers)
            if (baseChar != null && (event.isCtrlPressed || event.isAltPressed || event.isMetaPressed || !modifierLock.isEmpty)) {
                TerminalKey.CharKey(baseChar)
            } else {
                val unicode = event.unicodeChar
                when {
                    unicode > 0 -> TerminalKey.CharKey(unicode.toChar())
                    baseChar != null -> TerminalKey.CharKey(baseChar)
                    else -> null
                }
            }
        }
    }

    private fun keyCodeToBaseChar(keyCode: Int, shift: Boolean): Char? = when (keyCode) {
        in KeyEvent.KEYCODE_A..KeyEvent.KEYCODE_Z -> {
            val base = ('a'.code + (keyCode - KeyEvent.KEYCODE_A)).toChar()
            if (shift) base.uppercaseChar() else base
        }
        in KeyEvent.KEYCODE_0..KeyEvent.KEYCODE_9 -> {
            val digits = "0123456789"
            val shifted = ")!@#$%^&*("
            val idx = keyCode - KeyEvent.KEYCODE_0
            if (shift) shifted[idx] else digits[idx]
        }
        KeyEvent.KEYCODE_MINUS -> if (shift) '_' else '-'
        KeyEvent.KEYCODE_EQUALS -> if (shift) '+' else '='
        KeyEvent.KEYCODE_LEFT_BRACKET -> if (shift) '{' else '['
        KeyEvent.KEYCODE_RIGHT_BRACKET -> if (shift) '}' else ']'
        KeyEvent.KEYCODE_BACKSLASH -> if (shift) '|' else '\\'
        KeyEvent.KEYCODE_SEMICOLON -> if (shift) ':' else ';'
        KeyEvent.KEYCODE_APOSTROPHE -> if (shift) '"' else '\''
        KeyEvent.KEYCODE_COMMA -> if (shift) '<' else ','
        KeyEvent.KEYCODE_PERIOD -> if (shift) '>' else '.'
        KeyEvent.KEYCODE_SLASH -> if (shift) '?' else '/'
        KeyEvent.KEYCODE_GRAVE -> if (shift) '~' else '`'
        else -> null
    }
}
