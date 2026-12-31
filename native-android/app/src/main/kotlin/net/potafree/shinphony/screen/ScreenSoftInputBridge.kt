package net.potafree.shinphony.screen

import android.content.Context
import android.graphics.Color
import android.text.InputType
import android.view.KeyEvent
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.InputMethodManager
import android.widget.EditText

sealed interface ScreenSoftInputAction {
    data class Text(val text: String) : ScreenSoftInputAction
    data class KeyTap(val keysym: Long) : ScreenSoftInputAction
}

/**
 * Pure JVM mapper translating Android soft-keyboard committed Unicode text and control keys
 * into Engine C `Text` / X11 keysym `Key` actions.
 */
object ScreenSoftInputMapper {
    const val KEYSYM_BACKSPACE: Long = 0xFF08L
    const val KEYSYM_TAB: Long = 0xFF09L
    const val KEYSYM_RETURN: Long = 0xFF0DL
    const val KEYSYM_ESCAPE: Long = 0xFF1BL
    const val KEYSYM_LEFT: Long = 0xFF51L
    const val KEYSYM_UP: Long = 0xFF52L
    const val KEYSYM_RIGHT: Long = 0xFF53L
    const val KEYSYM_DOWN: Long = 0xFF54L

    fun fromCommittedText(text: String): List<ScreenSoftInputAction> {
        if (text.isEmpty()) return emptyList()
        val actions = ArrayList<ScreenSoftInputAction>()
        val run = StringBuilder()
        var i = 0
        while (i < text.length) {
            val ch = text[i]
            if (ch == '\r' || ch == '\n') {
                if (run.isNotEmpty()) {
                    actions.add(ScreenSoftInputAction.Text(run.toString()))
                    run.setLength(0)
                }
                actions.add(ScreenSoftInputAction.KeyTap(KEYSYM_RETURN))
                if (ch == '\r' && i + 1 < text.length && text[i + 1] == '\n') {
                    i += 1
                }
            } else {
                run.append(ch)
            }
            i += 1
        }
        if (run.isNotEmpty()) {
            actions.add(ScreenSoftInputAction.Text(run.toString()))
        }
        return actions
    }

    fun fromDeleteSurrounding(beforeLength: Int): List<ScreenSoftInputAction> {
        if (beforeLength <= 0) return emptyList()
        val count = beforeLength.coerceAtMost(MAX_DELETE_BURST)
        return List(count) { ScreenSoftInputAction.KeyTap(KEYSYM_BACKSPACE) }
    }

    fun keysymForKeyCode(keyCode: Int): Long? = when (keyCode) {
        KeyEvent.KEYCODE_DEL -> KEYSYM_BACKSPACE
        KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> KEYSYM_RETURN
        KeyEvent.KEYCODE_TAB -> KEYSYM_TAB
        KeyEvent.KEYCODE_ESCAPE -> KEYSYM_ESCAPE
        KeyEvent.KEYCODE_DPAD_LEFT -> KEYSYM_LEFT
        KeyEvent.KEYCODE_DPAD_UP -> KEYSYM_UP
        KeyEvent.KEYCODE_DPAD_RIGHT -> KEYSYM_RIGHT
        KeyEvent.KEYCODE_DPAD_DOWN -> KEYSYM_DOWN
        else -> null
    }

    private const val MAX_DELETE_BURST: Int = 32
}

/**
 * In-window focusable soft-input bridge (`EditText` hosted inside the same Activity Window —
 * ZERO `Dialog`/`Popup`) forwarding committed Unicode text via [onCommitText] and Backspace/Enter
 * keys via [onKeyEvent].
 */
class ScreenSoftInputBridgeView(
    context: Context,
) : EditText(context) {

    var onCommitText: ((String) -> Unit)? = null
    var onKeyEvent: ((keysym: Long, down: Boolean) -> Unit)? = null

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        isCursorVisible = false
        setBackgroundColor(Color.TRANSPARENT)
        setTextColor(Color.TRANSPARENT)
        alpha = 0f
        inputType = InputType.TYPE_CLASS_TEXT or
            InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
            InputType.TYPE_TEXT_FLAG_MULTI_LINE
        imeOptions = EditorInfo.IME_ACTION_NONE or
            EditorInfo.IME_FLAG_NO_EXTRACT_UI or
            EditorInfo.IME_FLAG_NO_FULLSCREEN
        resetSentinel()
    }

    internal fun resetSentinel() {
        setText(SENTINEL_TEXT)
        setSelection(SENTINEL_TEXT.length)
    }

    fun showKeyboard() {
        resetSentinel()
        requestFocus()
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager ?: return
        imm.showSoftInput(this, InputMethodManager.SHOW_IMPLICIT)
    }

    fun hideKeyboard() {
        val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager
        imm?.hideSoftInputFromWindow(windowToken, 0)
        clearFocus()
    }

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        outAttrs.inputType = inputType
        outAttrs.imeOptions = imeOptions
        val base = super.onCreateInputConnection(outAttrs) ?: return null
        return object : InputConnectionWrapper(base, true) {
            override fun commitText(text: CharSequence?, newCursorPosition: Int): Boolean {
                val str = text?.toString().orEmpty()
                dispatchActions(ScreenSoftInputMapper.fromCommittedText(str))
                super.finishComposingText()
                resetSentinel()
                return true
            }

            override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
                if (beforeLength > 0) {
                    dispatchActions(ScreenSoftInputMapper.fromDeleteSurrounding(beforeLength))
                    super.finishComposingText()
                    resetSentinel()
                    return true
                }
                return super.deleteSurroundingText(beforeLength, afterLength)
            }

            override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean {
                if (beforeLength > 0) {
                    dispatchActions(ScreenSoftInputMapper.fromDeleteSurrounding(beforeLength))
                    super.finishComposingText()
                    resetSentinel()
                    return true
                }
                return super.deleteSurroundingTextInCodePoints(beforeLength, afterLength)
            }

            override fun sendKeyEvent(event: KeyEvent): Boolean {
                if (handleKeyEvent(event)) return true
                return super.sendKeyEvent(event)
            }
        }
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (handleKeyEvent(event)) return true
        return super.dispatchKeyEvent(event)
    }

    private fun handleKeyEvent(event: KeyEvent): Boolean {
        val keysym = ScreenSoftInputMapper.keysymForKeyCode(event.keyCode)
        if (keysym != null) {
            when (event.action) {
                KeyEvent.ACTION_DOWN -> onKeyEvent?.invoke(keysym, true)
                KeyEvent.ACTION_UP -> onKeyEvent?.invoke(keysym, false)
            }
            return true
        }
        if (event.action == KeyEvent.ACTION_DOWN) {
            val codePoint = event.unicodeChar
            if (codePoint != 0) {
                val text = String(Character.toChars(codePoint))
                dispatchActions(ScreenSoftInputMapper.fromCommittedText(text))
                return true
            }
        }
        return false
    }

    private fun dispatchActions(actions: List<ScreenSoftInputAction>) {
        for (action in actions) {
            when (action) {
                is ScreenSoftInputAction.Text -> onCommitText?.invoke(action.text)
                is ScreenSoftInputAction.KeyTap -> {
                    onKeyEvent?.invoke(action.keysym, true)
                    onKeyEvent?.invoke(action.keysym, false)
                }
            }
        }
    }

    companion object {
        internal const val SENTINEL_TEXT: String = " "
    }
}
