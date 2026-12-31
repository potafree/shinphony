package net.potafree.shinphony.core.models.terminal

sealed interface TerminalKey {
    data class Text(val text: String) : TerminalKey
    data class CharKey(val ch: Char) : TerminalKey
    data object Enter : TerminalKey
    data object Backspace : TerminalKey
    data object Tab : TerminalKey
    data object Escape : TerminalKey
    data object Space : TerminalKey
    data object ArrowUp : TerminalKey
    data object ArrowDown : TerminalKey
    data object ArrowLeft : TerminalKey
    data object ArrowRight : TerminalKey
    data object Home : TerminalKey
    data object End : TerminalKey
    data object Insert : TerminalKey
    data object Delete : TerminalKey
    data object PageUp : TerminalKey
    data object PageDown : TerminalKey
    data class Function(val index: Int) : TerminalKey
    data class Accessory(val action: TerminalAccessoryAction, val tmuxPrefix: String? = null) : TerminalKey
}

object TerminalKeyEncoder {
    fun encode(
        key: TerminalKey,
        modifiers: TerminalShortcutModifiers = TerminalShortcutModifiers(),
        applicationCursor: Boolean = false,
    ): String = when (key) {
        is TerminalKey.Text -> encodePrintable(key.text, modifiers)
        is TerminalKey.CharKey -> encodeChar(key.ch, modifiers)
        TerminalKey.Enter -> if (modifiers.alt || modifiers.meta) "\u001b\r" else "\r"
        TerminalKey.Backspace -> if (modifiers.alt || modifiers.meta) "\u001b\u007f" else "\u007f"
        TerminalKey.Tab -> encodeShortcut(TerminalShortcutKey.TAB, modifiers, applicationCursor)
        TerminalKey.Escape -> "\u001b"
        TerminalKey.Space -> encodeChar(' ', modifiers)
        TerminalKey.ArrowUp -> encodeShortcut(TerminalShortcutKey.ARROW_UP, modifiers, applicationCursor)
        TerminalKey.ArrowDown -> encodeShortcut(TerminalShortcutKey.ARROW_DOWN, modifiers, applicationCursor)
        TerminalKey.ArrowLeft -> encodeShortcut(TerminalShortcutKey.ARROW_LEFT, modifiers, applicationCursor)
        TerminalKey.ArrowRight -> encodeShortcut(TerminalShortcutKey.ARROW_RIGHT, modifiers, applicationCursor)
        TerminalKey.Home -> encodeShortcut(TerminalShortcutKey.HOME, modifiers, applicationCursor)
        TerminalKey.End -> encodeShortcut(TerminalShortcutKey.END, modifiers, applicationCursor)
        TerminalKey.Insert -> encodeShortcut(TerminalShortcutKey.INSERT, modifiers, applicationCursor)
        TerminalKey.Delete -> encodeShortcut(TerminalShortcutKey.DELETE, modifiers, applicationCursor)
        TerminalKey.PageUp -> encodeShortcut(TerminalShortcutKey.PAGE_UP, modifiers, applicationCursor)
        TerminalKey.PageDown -> encodeShortcut(TerminalShortcutKey.PAGE_DOWN, modifiers, applicationCursor)
        is TerminalKey.Function -> {
            val shortcut = functionKey(key.index) ?: return ""
            shortcut.sequence(modifiers)
        }
        is TerminalKey.Accessory -> {
            val held = buildSet {
                if (modifiers.control) add(LockableModifier.CONTROL)
                if (modifiers.alt) add(LockableModifier.ALT)
            }
            encodeKeyBarAction(key.action, held, key.tmuxPrefix, applicationCursor)
        }
    }

    fun encodeBytes(
        key: TerminalKey,
        modifiers: TerminalShortcutModifiers = TerminalShortcutModifiers(),
        applicationCursor: Boolean = false,
    ): ByteArray = encode(key, modifiers, applicationCursor).toByteArray(Charsets.UTF_8)

    fun encodePrintable(
        text: String,
        modifiers: TerminalShortcutModifiers = TerminalShortcutModifiers(),
    ): String {
        if (text.isEmpty()) return ""
        if (text.length == 1 && (modifiers.control || modifiers.alt || modifiers.meta)) {
            return encodeChar(text[0], modifiers)
        }
        return if (modifiers.alt || modifiers.meta) "\u001b$text" else text
    }

    fun encodeControlChar(ch: Char): Char? = when (ch) {
        in 'a'..'z', in 'A'..'Z' -> (ch.code and 0x1F).toChar()
        '@', ' ' -> '\u0000'
        '[' -> '\u001b'
        '\\' -> '\u001c'
        ']' -> '\u001d'
        '^' -> '\u001e'
        '_' -> '\u001f'
        '?' -> '\u007f'
        else -> null
    }

    fun encodeKeyBarAction(
        action: TerminalAccessoryAction,
        held: Set<LockableModifier> = emptySet(),
        tmuxPrefix: String? = null,
        applicationCursor: Boolean = false,
    ): String {
        if (action == TerminalAccessoryAction.TMUX) {
            return TerminalAccessoryAction.tmuxCopyModeSequence(tmuxPrefix)
        }
        val shortcut = action.shortcutKey ?: return ""
        val intrinsic = action.intrinsicModifiers
        val combined = TerminalShortcutModifiers(
            control = LockableModifier.CONTROL in held || intrinsic.control,
            alt = LockableModifier.ALT in held || intrinsic.alt,
            shift = intrinsic.shift,
            meta = intrinsic.meta,
        )
        return encodeShortcut(shortcut, combined, applicationCursor)
    }

    private fun encodeChar(ch: Char, modifiers: TerminalShortcutModifiers): String {
        val base = if (modifiers.control) {
            encodeControlChar(ch)?.toString() ?: ch.toString()
        } else {
            ch.toString()
        }
        return if (modifiers.alt || modifiers.meta) "\u001b$base" else base
    }

    private fun encodeShortcut(
        key: TerminalShortcutKey,
        modifiers: TerminalShortcutModifiers,
        applicationCursor: Boolean,
    ): String {
        if (!modifiers.hasAny && applicationCursor) {
            when (key) {
                TerminalShortcutKey.ARROW_UP -> return "\u001bOA"
                TerminalShortcutKey.ARROW_DOWN -> return "\u001bOB"
                TerminalShortcutKey.ARROW_RIGHT -> return "\u001bOC"
                TerminalShortcutKey.ARROW_LEFT -> return "\u001bOD"
                TerminalShortcutKey.HOME -> return "\u001bOH"
                TerminalShortcutKey.END -> return "\u001bOF"
                else -> {}
            }
        }
        return key.sequence(modifiers)
    }

    private fun functionKey(index: Int): TerminalShortcutKey? = when (index) {
        1 -> TerminalShortcutKey.F1
        2 -> TerminalShortcutKey.F2
        3 -> TerminalShortcutKey.F3
        4 -> TerminalShortcutKey.F4
        5 -> TerminalShortcutKey.F5
        6 -> TerminalShortcutKey.F6
        7 -> TerminalShortcutKey.F7
        8 -> TerminalShortcutKey.F8
        9 -> TerminalShortcutKey.F9
        10 -> TerminalShortcutKey.F10
        11 -> TerminalShortcutKey.F11
        12 -> TerminalShortcutKey.F12
        else -> null
    }
}

enum class MouseButton(val code: Int) {
    LEFT(0),
    MIDDLE(1),
    RIGHT(2),
    NONE(3),
    WHEEL_UP(64),
    WHEEL_DOWN(65),
    WHEEL_LEFT(66),
    WHEEL_RIGHT(67),
}

enum class MouseAction {
    PRESS,
    RELEASE,
    MOTION,
}

enum class MouseTracking {
    NONE,
    X10,
    NORMAL,
    BUTTON,
    ANY,
}

enum class ScreenBuffer {
    PRIMARY,
    ALTERNATE,
}

data class MouseMode(
    val tracking: MouseTracking = MouseTracking.NONE,
    val alternateScroll: Boolean = true,
) {
    val reportsWheel: Boolean
        get() = when (tracking) {
            MouseTracking.NORMAL, MouseTracking.BUTTON, MouseTracking.ANY -> true
            MouseTracking.NONE, MouseTracking.X10 -> false
        }
}

enum class ScrollSource {
    PLAIN,
    HC,
}

enum class ScrollRoute {
    SCROLLBACK,
    ARROWS,
    WHEEL_REPORTS,
}

object MouseReporter {
    fun encodeSgr(
        button: MouseButton,
        action: MouseAction,
        col: Int,
        row: Int,
        maxCols: Int = Int.MAX_VALUE,
        maxRows: Int = Int.MAX_VALUE,
        shift: Boolean = false,
        alt: Boolean = false,
        control: Boolean = false,
    ): String {
        val clampedCol = col.coerceIn(1, maxCols.coerceAtLeast(1))
        val clampedRow = row.coerceIn(1, maxRows.coerceAtLeast(1))
        var btn = button.code
        if (shift) btn = btn or 4
        if (alt) btn = btn or 8
        if (control) btn = btn or 16
        if (action == MouseAction.MOTION) btn = btn or 32
        val suffix = if (action == MouseAction.RELEASE) 'm' else 'M'
        return "\u001b[<$btn;$clampedCol;$clampedRow$suffix"
    }

    fun encodeSgrBytes(
        button: MouseButton,
        action: MouseAction,
        col: Int,
        row: Int,
        maxCols: Int = Int.MAX_VALUE,
        maxRows: Int = Int.MAX_VALUE,
        shift: Boolean = false,
        alt: Boolean = false,
        control: Boolean = false,
    ): ByteArray = encodeSgr(button, action, col, row, maxCols, maxRows, shift, alt, control).toByteArray(Charsets.UTF_8)

    fun encodeWheel(
        up: Boolean,
        col: Int,
        row: Int,
        maxCols: Int = Int.MAX_VALUE,
        maxRows: Int = Int.MAX_VALUE,
    ): String = encodeSgr(
        button = if (up) MouseButton.WHEEL_UP else MouseButton.WHEEL_DOWN,
        action = MouseAction.PRESS,
        col = col,
        row = row,
        maxCols = maxCols,
        maxRows = maxRows,
    )
}

sealed interface ScrollDispatch {
    data class Scrollback(val lines: Int) : ScrollDispatch
    data class MouseWheel(val events: List<String>) : ScrollDispatch
    data class ArrowKeys(val sequence: String) : ScrollDispatch
    data object None : ScrollDispatch
}

object ViewportScrollRouter {
    fun route(screen: ScreenBuffer, mouseMode: MouseMode, source: ScrollSource): ScrollRoute =
        when (screen) {
            ScreenBuffer.PRIMARY -> {
                if (source == ScrollSource.HC) ScrollRoute.SCROLLBACK
                else if (mouseMode.reportsWheel) ScrollRoute.WHEEL_REPORTS
                else ScrollRoute.SCROLLBACK
            }
            ScreenBuffer.ALTERNATE -> {
                if (mouseMode.reportsWheel) ScrollRoute.WHEEL_REPORTS
                else if (mouseMode.alternateScroll) ScrollRoute.ARROWS
                else ScrollRoute.SCROLLBACK
            }
        }

    fun dispatch(
        lineDelta: Int,
        screen: ScreenBuffer,
        mouseMode: MouseMode,
        source: ScrollSource,
        col: Int = 1,
        row: Int = 1,
        maxCols: Int = Int.MAX_VALUE,
        maxRows: Int = Int.MAX_VALUE,
        applicationCursor: Boolean = false,
    ): ScrollDispatch {
        if (lineDelta == 0) return ScrollDispatch.None
        val count = kotlin.math.abs(lineDelta)
        val up = lineDelta > 0
        return when (route(screen, mouseMode, source)) {
            ScrollRoute.SCROLLBACK -> ScrollDispatch.Scrollback(lineDelta)
            ScrollRoute.WHEEL_REPORTS -> {
                val event = MouseReporter.encodeWheel(up = up, col = col, row = row, maxCols = maxCols, maxRows = maxRows)
                ScrollDispatch.MouseWheel(List(count) { event })
            }
            ScrollRoute.ARROWS -> {
                val arrow = TerminalKeyEncoder.encode(
                    key = if (up) TerminalKey.ArrowUp else TerminalKey.ArrowDown,
                    applicationCursor = applicationCursor,
                )
                ScrollDispatch.ArrowKeys(arrow.repeat(count))
            }
        }
    }
}
