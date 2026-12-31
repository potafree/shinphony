package net.potafree.shinphony.core.models.terminal

data class TerminalShortcutModifiers(
    val control: Boolean = false,
    val alt: Boolean = false,
    val shift: Boolean = false,
    val meta: Boolean = false,
) {
    val hasAny: Boolean get() = control || alt || shift || meta
    val xtermModifierCode: Int
        get() = 1 + (if (shift) 1 else 0) + (if (alt) 2 else 0) + (if (control) 4 else 0) + (if (meta) 8 else 0)

    fun displayLabel(keyLabel: String): String {
        val parts = mutableListOf<String>()
        if (control) parts.add("Ctrl")
        if (alt) parts.add("Alt")
        if (shift) parts.add("Shift")
        if (meta) parts.add("Cmd")
        parts.add(keyLabel)
        return parts.joinToString("+")
    }
}

enum class TerminalShortcutKey(val rawValue: String) {
    A("a"), B("b"), C("c"), D("d"), E("e"), F("f"), G("g"), H("h"), I("i"), J("j"),
    K("k"), L("l"), M("m"), N("n"), O("o"), P("p"), Q("q"), R("r"), S("s"), T("t"),
    U("u"), V("v"), W("w"), X("x"), Y("y"), Z("z"),
    DIGIT_0("digit0"), DIGIT_1("digit1"), DIGIT_2("digit2"), DIGIT_3("digit3"), DIGIT_4("digit4"),
    DIGIT_5("digit5"), DIGIT_6("digit6"), DIGIT_7("digit7"), DIGIT_8("digit8"), DIGIT_9("digit9"),
    SPACE("space"), MINUS("minus"), EQUAL("equal"),
    BRACKET_LEFT("bracketLeft"), BRACKET_RIGHT("bracketRight"), BACKSLASH("backslash"),
    SEMICOLON("semicolon"), QUOTE("quote"), COMMA("comma"), PERIOD("period"), SLASH("slash"), BACKTICK("backtick"),
    ESCAPE("escape"), TAB("tab"), ENTER("enter"), BACKSPACE("backspace"), DELETE("delete"), INSERT("insert"),
    HOME("home"), END("end"), PAGE_UP("pageUp"), PAGE_DOWN("pageDown"),
    ARROW_UP("arrowUp"), ARROW_DOWN("arrowDown"), ARROW_LEFT("arrowLeft"), ARROW_RIGHT("arrowRight"),
    F1("f1"), F2("f2"), F3("f3"), F4("f4"), F5("f5"), F6("f6"),
    F7("f7"), F8("f8"), F9("f9"), F10("f10"), F11("f11"), F12("f12"),
    ;

    val label: String
        get() = when (this) {
            A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z ->
                rawValue.uppercase()
            DIGIT_0 -> "0"; DIGIT_1 -> "1"; DIGIT_2 -> "2"; DIGIT_3 -> "3"; DIGIT_4 -> "4"
            DIGIT_5 -> "5"; DIGIT_6 -> "6"; DIGIT_7 -> "7"; DIGIT_8 -> "8"; DIGIT_9 -> "9"
            SPACE -> "Space"; MINUS -> "-"; EQUAL -> "="
            BRACKET_LEFT -> "["; BRACKET_RIGHT -> "]"; BACKSLASH -> "\\"
            SEMICOLON -> ";"; QUOTE -> "'"; COMMA -> ","; PERIOD -> "."; SLASH -> "/"; BACKTICK -> "`"
            ESCAPE -> "Esc"; TAB -> "Tab"; ENTER -> "Enter"; BACKSPACE -> "Backspace"
            DELETE -> "Delete"; INSERT -> "Insert"; HOME -> "Home"; END -> "End"
            PAGE_UP -> "Page Up"; PAGE_DOWN -> "Page Down"
            ARROW_UP -> "Up"; ARROW_DOWN -> "Down"; ARROW_LEFT -> "Left"; ARROW_RIGHT -> "Right"
            F1 -> "F1"; F2 -> "F2"; F3 -> "F3"; F4 -> "F4"; F5 -> "F5"; F6 -> "F6"
            F7 -> "F7"; F8 -> "F8"; F9 -> "F9"; F10 -> "F10"; F11 -> "F11"; F12 -> "F12"
        }

    val literal: String?
        get() = when (this) {
            A, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z -> rawValue
            DIGIT_0 -> "0"; DIGIT_1 -> "1"; DIGIT_2 -> "2"; DIGIT_3 -> "3"; DIGIT_4 -> "4"
            DIGIT_5 -> "5"; DIGIT_6 -> "6"; DIGIT_7 -> "7"; DIGIT_8 -> "8"; DIGIT_9 -> "9"
            SPACE -> " "; MINUS -> "-"; EQUAL -> "="
            BRACKET_LEFT -> "["; BRACKET_RIGHT -> "]"; BACKSLASH -> "\\"
            SEMICOLON -> ";"; QUOTE -> "'"; COMMA -> ","; PERIOD -> "."; SLASH -> "/"; BACKTICK -> "`"
            else -> null
        }

    val shiftedLiteral: String?
        get() = when (this) {
            DIGIT_0 -> ")"; DIGIT_1 -> "!"; DIGIT_2 -> "@"; DIGIT_3 -> "#"; DIGIT_4 -> "$"
            DIGIT_5 -> "%"; DIGIT_6 -> "^"; DIGIT_7 -> "&"; DIGIT_8 -> "*"; DIGIT_9 -> "("
            MINUS -> "_"; EQUAL -> "+"; BRACKET_LEFT -> "{"; BRACKET_RIGHT -> "}"; BACKSLASH -> "|"
            SEMICOLON -> ":"; QUOTE -> "\""; COMMA -> "<"; PERIOD -> ">"; SLASH -> "?"; BACKTICK -> "~"
            else -> null
        }

    val action: TerminalAccessoryAction?
        get() = when (this) {
            ESCAPE -> TerminalAccessoryAction.ESCAPE
            TAB -> TerminalAccessoryAction.TAB
            ENTER -> TerminalAccessoryAction.ENTER
            BACKSPACE -> TerminalAccessoryAction.BACKSPACE
            DELETE -> TerminalAccessoryAction.DELETE
            INSERT -> TerminalAccessoryAction.INSERT
            HOME -> TerminalAccessoryAction.HOME
            END -> TerminalAccessoryAction.END
            PAGE_UP -> TerminalAccessoryAction.PAGE_UP
            PAGE_DOWN -> TerminalAccessoryAction.PAGE_DOWN
            ARROW_UP -> TerminalAccessoryAction.ARROW_UP
            ARROW_DOWN -> TerminalAccessoryAction.ARROW_DOWN
            ARROW_LEFT -> TerminalAccessoryAction.ARROW_LEFT
            ARROW_RIGHT -> TerminalAccessoryAction.ARROW_RIGHT
            F1 -> TerminalAccessoryAction.F1
            F2 -> TerminalAccessoryAction.F2
            F3 -> TerminalAccessoryAction.F3
            F4 -> TerminalAccessoryAction.F4
            F5 -> TerminalAccessoryAction.F5
            F6 -> TerminalAccessoryAction.F6
            F7 -> TerminalAccessoryAction.F7
            F8 -> TerminalAccessoryAction.F8
            F9 -> TerminalAccessoryAction.F9
            F10 -> TerminalAccessoryAction.F10
            F11 -> TerminalAccessoryAction.F11
            F12 -> TerminalAccessoryAction.F12
            else -> null
        }

    val controlCode: Int?
        get() = when (this) {
            SPACE -> 0x00
            BRACKET_LEFT -> 0x1B
            BRACKET_RIGHT -> 0x1D
            BACKSLASH -> 0x1C
            else -> null
        }

    val shiftedControlCode: Int?
        get() = when (this) {
            MINUS -> 0x1F
            SLASH -> 0x7F
            else -> null
        }

    fun sequence(modifiers: TerminalShortcutModifiers): String {
        val base = baseSequence(modifiers)
        if (base.isEmpty()) return ""
        if (literal != null && (modifiers.alt || modifiers.meta)) {
            return "\u001b$base"
        }
        return base
    }

    private fun baseSequence(modifiers: TerminalShortcutModifiers): String {
        controlSequence(modifiers)?.let { return it }
        action?.let { act ->
            modifiedSpecialSequence(modifiers)?.let { return it }
            if (modifiers.shift && this == TAB) return TerminalAccessoryAction.SHIFT_TAB.sequence()
            return act.sequence()
        }
        if (modifiers.shift && shiftedLiteral != null) return shiftedLiteral!!
        return literal ?: ""
    }

    private fun controlSequence(modifiers: TerminalShortcutModifiers): String? {
        if (!modifiers.control) return null
        val lit = literal
        if (lit != null && lit.length == 1 && lit[0] in 'a'..'z') {
            return (lit[0].code and 0x1F).toChar().toString()
        }
        val code = if (modifiers.shift && shiftedControlCode != null) shiftedControlCode else controlCode
        return code?.toChar()?.toString()
    }

    private fun modifiedSpecialSequence(modifiers: TerminalShortcutModifiers): String? {
        if (!modifiers.hasAny || this == ESCAPE || this == ENTER) return null
        val code = modifiers.xtermModifierCode
        return when {
            this == TAB && modifiers.shift && !modifiers.control && !modifiers.alt ->
                TerminalAccessoryAction.SHIFT_TAB.sequence()
            this == ARROW_UP -> "\u001b[1;${code}A"
            this == ARROW_DOWN -> "\u001b[1;${code}B"
            this == ARROW_RIGHT -> "\u001b[1;${code}C"
            this == ARROW_LEFT -> "\u001b[1;${code}D"
            this == HOME -> "\u001b[1;${code}H"
            this == END -> "\u001b[1;${code}F"
            this == INSERT -> "\u001b[2;${code}~"
            this == DELETE -> "\u001b[3;${code}~"
            this == PAGE_UP -> "\u001b[5;${code}~"
            this == PAGE_DOWN -> "\u001b[6;${code}~"
            this == F1 -> "\u001b[1;${code}P"
            this == F2 -> "\u001b[1;${code}Q"
            this == F3 -> "\u001b[1;${code}R"
            this == F4 -> "\u001b[1;${code}S"
            this == F5 -> "\u001b[15;${code}~"
            this == F6 -> "\u001b[17;${code}~"
            this == F7 -> "\u001b[18;${code}~"
            this == F8 -> "\u001b[19;${code}~"
            this == F9 -> "\u001b[20;${code}~"
            this == F10 -> "\u001b[21;${code}~"
            this == F11 -> "\u001b[23;${code}~"
            this == F12 -> "\u001b[24;${code}~"
            else -> null
        }
    }

    companion object {
        fun byName(name: String?): TerminalShortcutKey? {
            val mapped = if (name == "backquote") "backtick" else name ?: return null
            return entries.firstOrNull { it.rawValue == mapped }
        }
    }
}

enum class TerminalAccessoryAction(val rawValue: String) {
    ESCAPE("escape"),
    TAB("tab"),
    SHIFT_TAB("shiftTab"),
    ENTER("enter"),
    SPACE("space"),
    BACKSPACE("backspace"),
    DELETE("delete"),
    INSERT("insert"),
    HOME("home"),
    END("end"),
    PAGE_UP("pageUp"),
    PAGE_DOWN("pageDown"),
    ARROW_UP("arrowUp"),
    ARROW_DOWN("arrowDown"),
    ARROW_LEFT("arrowLeft"),
    ARROW_RIGHT("arrowRight"),
    F1("f1"), F2("f2"), F3("f3"), F4("f4"), F5("f5"), F6("f6"),
    F7("f7"), F8("f8"), F9("f9"), F10("f10"), F11("f11"), F12("f12"),
    CTRL_C("ctrlC"), CTRL_D("ctrlD"), CTRL_Z("ctrlZ"), CTRL_L("ctrlL"),
    CTRL_A("ctrlA"), CTRL_E("ctrlE"), CTRL_K("ctrlK"), CTRL_U("ctrlU"),
    COMMAND_MODIFIER("commandModifier"),
    TMUX("tmux"),
    PASTE("paste"),
    SWITCHER("switcher"),
    ATTACH("attach"),
    VOICE("voice"),
    ;

    val isToolAction: Boolean get() = this == SWITCHER || this == ATTACH || this == VOICE

    val label: String
        get() = when (this) {
            ESCAPE -> "Esc"
            TAB -> "Tab"
            SHIFT_TAB -> "Shift+Tab"
            ENTER -> "Enter"
            SPACE -> "Space"
            BACKSPACE -> "Backspace"
            DELETE -> "Delete"
            INSERT -> "Insert"
            HOME -> "Home"
            END -> "End"
            PAGE_UP -> "Page Up"
            PAGE_DOWN -> "Page Down"
            ARROW_UP -> "Up"
            ARROW_DOWN -> "Down"
            ARROW_LEFT -> "Left"
            ARROW_RIGHT -> "Right"
            F1 -> "F1"; F2 -> "F2"; F3 -> "F3"; F4 -> "F4"; F5 -> "F5"; F6 -> "F6"
            F7 -> "F7"; F8 -> "F8"; F9 -> "F9"; F10 -> "F10"; F11 -> "F11"; F12 -> "F12"
            CTRL_C -> "Ctrl+C"; CTRL_D -> "Ctrl+D"; CTRL_Z -> "Ctrl+Z"; CTRL_L -> "Ctrl+L"
            CTRL_A -> "Ctrl+A"; CTRL_E -> "Ctrl+E"; CTRL_K -> "Ctrl+K"; CTRL_U -> "Ctrl+U"
            COMMAND_MODIFIER -> "Cmd"
            TMUX -> "tmux"
            PASTE -> "Paste"
            SWITCHER -> "Switcher"
            ATTACH -> "Attach"
            VOICE -> "Voice"
        }

    val shortcutKey: TerminalShortcutKey?
        get() = when (this) {
            ESCAPE -> TerminalShortcutKey.ESCAPE
            TAB, SHIFT_TAB -> TerminalShortcutKey.TAB
            ENTER -> TerminalShortcutKey.ENTER
            SPACE -> TerminalShortcutKey.SPACE
            BACKSPACE -> TerminalShortcutKey.BACKSPACE
            DELETE -> TerminalShortcutKey.DELETE
            INSERT -> TerminalShortcutKey.INSERT
            HOME -> TerminalShortcutKey.HOME
            END -> TerminalShortcutKey.END
            PAGE_UP -> TerminalShortcutKey.PAGE_UP
            PAGE_DOWN -> TerminalShortcutKey.PAGE_DOWN
            ARROW_UP -> TerminalShortcutKey.ARROW_UP
            ARROW_DOWN -> TerminalShortcutKey.ARROW_DOWN
            ARROW_LEFT -> TerminalShortcutKey.ARROW_LEFT
            ARROW_RIGHT -> TerminalShortcutKey.ARROW_RIGHT
            F1 -> TerminalShortcutKey.F1; F2 -> TerminalShortcutKey.F2; F3 -> TerminalShortcutKey.F3
            F4 -> TerminalShortcutKey.F4; F5 -> TerminalShortcutKey.F5; F6 -> TerminalShortcutKey.F6
            F7 -> TerminalShortcutKey.F7; F8 -> TerminalShortcutKey.F8; F9 -> TerminalShortcutKey.F9
            F10 -> TerminalShortcutKey.F10; F11 -> TerminalShortcutKey.F11; F12 -> TerminalShortcutKey.F12
            CTRL_C -> TerminalShortcutKey.C; CTRL_D -> TerminalShortcutKey.D
            CTRL_Z -> TerminalShortcutKey.Z; CTRL_L -> TerminalShortcutKey.L
            CTRL_A -> TerminalShortcutKey.A; CTRL_E -> TerminalShortcutKey.E
            CTRL_K -> TerminalShortcutKey.K; CTRL_U -> TerminalShortcutKey.U
            COMMAND_MODIFIER, TMUX, PASTE, SWITCHER, ATTACH, VOICE -> null
        }

    val intrinsicModifiers: TerminalShortcutModifiers
        get() = when (this) {
            SHIFT_TAB -> TerminalShortcutModifiers(shift = true)
            CTRL_C, CTRL_D, CTRL_Z, CTRL_L, CTRL_A, CTRL_E, CTRL_K, CTRL_U ->
                TerminalShortcutModifiers(control = true)
            else -> TerminalShortcutModifiers()
        }

    fun sequence(tmuxPrefix: String? = null): String = when (this) {
        ESCAPE -> "\u001b"
        TAB -> "\t"
        SHIFT_TAB -> "\u001b[Z"
        ENTER -> "\r"
        SPACE -> " "
        BACKSPACE -> "\u007f"
        DELETE -> "\u001b[3~"
        INSERT -> "\u001b[2~"
        HOME -> "\u001b[H"
        END -> "\u001b[F"
        PAGE_UP -> "\u001b[5~"
        PAGE_DOWN -> "\u001b[6~"
        ARROW_UP -> "\u001b[A"
        ARROW_DOWN -> "\u001b[B"
        ARROW_RIGHT -> "\u001b[C"
        ARROW_LEFT -> "\u001b[D"
        F1 -> "\u001bOP"
        F2 -> "\u001bOQ"
        F3 -> "\u001bOR"
        F4 -> "\u001bOS"
        F5 -> "\u001b[15~"
        F6 -> "\u001b[17~"
        F7 -> "\u001b[18~"
        F8 -> "\u001b[19~"
        F9 -> "\u001b[20~"
        F10 -> "\u001b[21~"
        F11 -> "\u001b[23~"
        F12 -> "\u001b[24~"
        CTRL_C -> "\u0003"
        CTRL_D -> "\u0004"
        CTRL_Z -> "\u001a"
        CTRL_L -> "\u000c"
        CTRL_A -> "\u0001"
        CTRL_E -> "\u0005"
        CTRL_K -> "\u000b"
        CTRL_U -> "\u0015"
        COMMAND_MODIFIER, PASTE, SWITCHER, ATTACH, VOICE -> ""
        TMUX -> tmuxCopyModeSequence(tmuxPrefix)
    }

    fun modifiedSequence(modifiers: TerminalShortcutModifiers): String? {
        val key = shortcutKey ?: return null
        val intrinsic = intrinsicModifiers
        return key.sequence(
            TerminalShortcutModifiers(
                control = modifiers.control || intrinsic.control,
                alt = modifiers.alt || intrinsic.alt,
                shift = modifiers.shift || intrinsic.shift,
                meta = modifiers.meta || intrinsic.meta,
            ),
        )
    }

    companion object {
        const val MAX_ACTIVE_ITEMS: Int = 28
        const val MAX_PINNED_ITEMS: Int = 3

        val defaultPinnedActions: List<TerminalAccessoryAction> = listOf(SWITCHER, VOICE, ENTER)
        val defaultActions: List<TerminalAccessoryAction> = listOf(
            ESCAPE, TAB, PASTE, ATTACH, ARROW_UP, ARROW_DOWN, ARROW_LEFT, ARROW_RIGHT,
            CTRL_C, CTRL_D, CTRL_Z, CTRL_L, BACKSPACE, HOME, END, PAGE_UP, PAGE_DOWN, TMUX,
        )
        val legacyDefaultActions: List<TerminalAccessoryAction> = listOf(
            TMUX, PAGE_UP, PAGE_DOWN, ESCAPE, TAB, ARROW_UP, ARROW_DOWN, ARROW_LEFT,
            ARROW_RIGHT, BACKSPACE, CTRL_C, CTRL_D, CTRL_Z, PASTE, CTRL_L, HOME, END,
        )
        val requiredDefaultActions: List<TerminalAccessoryAction> = listOf(TMUX, PAGE_UP, PAGE_DOWN)

        fun withRequiredDefaults(
            actions: List<TerminalAccessoryAction>,
            excluding: Set<TerminalAccessoryAction> = emptySet(),
        ): List<TerminalAccessoryAction> {
            val result = normalizeActiveActions(actions.filter { it !in excluding }).toMutableList()
            val needed = requiredDefaultActions.filter { it !in excluding }
            for ((index, action) in needed.withIndex()) {
                if (action in result) continue
                result.add(index.coerceIn(0, result.size), action)
            }
            if (result.size <= MAX_ACTIVE_ITEMS) return result
            for ((index, action) in needed.withIndex()) {
                val current = result.indexOf(action)
                if (current in 0 until MAX_ACTIVE_ITEMS) continue
                if (current >= 0) result.removeAt(current)
                result.add(index.coerceIn(0, result.size), action)
            }
            return result.take(MAX_ACTIVE_ITEMS)
        }

        fun normalizePinnedActions(actions: List<TerminalAccessoryAction>): List<TerminalAccessoryAction> {
            val seen = mutableSetOf<TerminalAccessoryAction>()
            val result = mutableListOf<TerminalAccessoryAction>()
            for (action in actions) {
                if (action == COMMAND_MODIFIER || !seen.add(action)) continue
                result.add(action)
                if (result.size == MAX_PINNED_ITEMS) break
            }
            return result
        }

        fun normalizeActiveActions(actions: List<TerminalAccessoryAction>): List<TerminalAccessoryAction> {
            val seen = mutableSetOf<TerminalAccessoryAction>()
            val result = mutableListOf<TerminalAccessoryAction>()
            for (action in actions) {
                if (!seen.add(action)) continue
                result.add(action)
                if (result.size == MAX_ACTIVE_ITEMS) break
            }
            return result
        }

        fun byName(name: String?): TerminalAccessoryAction? =
            name?.let { raw -> entries.firstOrNull { it.rawValue == raw } }

        fun tmuxPrefixSequence(rawValue: String?): String {
            val value = (rawValue ?: "").trim().lowercase()
            if (value.isEmpty()) return "\u0002"
            if (value == "none" || value == "off" || value == "disabled") return ""
            if (value == "esc" || value == "escape") return "\u001b"
            if (value == "tab") return "\t"
            val prefixes = listOf("ctrl+", "ctrl-", "control+", "control-", "c-", "^")
            for (prefix in prefixes) {
                if (value.startsWith(prefix)) {
                    val suffix = value.removePrefix(prefix)
                    if (suffix.isEmpty()) return "\u0002"
                    return (suffix[0].code and 0x1F).toChar().toString()
                }
            }
            return value
        }

        fun tmuxCopyModeSequence(rawValue: String?): String {
            val prefix = tmuxPrefixSequence(rawValue)
            return if (prefix.isEmpty()) "" else "$prefix["
        }
    }
}

enum class TerminalCustomActionKind(val rawValue: String, val label: String) {
    TEXT("text", "Text Macro"),
    SHORTCUT("shortcut", "Shortcut"),
    PASTE("paste", "Paste"),
    ;

    companion object {
        fun byName(name: String?): TerminalCustomActionKind? =
            name?.let { raw -> entries.firstOrNull { it.rawValue == raw } }
    }
}

data class TerminalCustomAction(
    val id: String,
    val label: String,
    val kind: TerminalCustomActionKind = TerminalCustomActionKind.TEXT,
    val text: String = "",
    val appendEnter: Boolean = false,
    val shortcutKey: TerminalShortcutKey = TerminalShortcutKey.R,
    val shortcutModifiers: TerminalShortcutModifiers = TerminalShortcutModifiers(control = true),
) {
    val inputText: String
        get() = when (kind) {
            TerminalCustomActionKind.TEXT -> if (appendEnter) "$text\r" else text
            TerminalCustomActionKind.SHORTCUT -> shortcutKey.sequence(shortcutModifiers)
            TerminalCustomActionKind.PASTE -> ""
        }

    val isRunnable: Boolean
        get() = kind == TerminalCustomActionKind.PASTE || inputText.isNotEmpty()

    val detail: String
        get() = when (kind) {
            TerminalCustomActionKind.TEXT -> if (appendEnter) "$text + Enter" else text
            TerminalCustomActionKind.SHORTCUT -> shortcutModifiers.displayLabel(shortcutKey.label)
            TerminalCustomActionKind.PASTE -> "Paste clipboard text"
        }

    fun normalized(): TerminalCustomAction {
        val trimmedLabel = label.trim().take(MAX_LABEL_LENGTH)
        val cappedText = text.take(MAX_TEXT_LENGTH)
        val fallbackLabel = when (kind) {
            TerminalCustomActionKind.TEXT -> "Macro"
            TerminalCustomActionKind.SHORTCUT -> shortcutModifiers.displayLabel(shortcutKey.label)
            TerminalCustomActionKind.PASTE -> "Paste"
        }
        return TerminalCustomAction(
            id = id,
            label = trimmedLabel.ifEmpty { fallbackLabel },
            kind = kind,
            text = if (kind == TerminalCustomActionKind.TEXT) cappedText else "",
            appendEnter = kind == TerminalCustomActionKind.TEXT && appendEnter,
            shortcutKey = shortcutKey,
            shortcutModifiers = shortcutModifiers,
        )
    }

    companion object {
        const val MAX_LABEL_LENGTH: Int = 24
        const val MAX_TEXT_LENGTH: Int = 2048
        const val MAX_CUSTOM_ACTIONS: Int = 100
    }
}

enum class LockableModifier(val rawValue: String) {
    CONTROL("control"),
    ALT("alt"),
}

enum class ModifierHold {
    OFF,
    ONCE,
    LOCKED,
}

class ModifierLock(
    private val holds: MutableMap<LockableModifier, ModifierHold> = mutableMapOf(),
    private val tappedAtMs: MutableMap<LockableModifier, Long> = mutableMapOf(),
) {
    fun holdOf(modifier: LockableModifier): ModifierHold = holds[modifier] ?: ModifierHold.OFF

    val held: Set<LockableModifier>
        get() = holds.filterValues { it != ModifierHold.OFF }.keys.toSet()

    val isEmpty: Boolean get() = held.isEmpty()

    fun tap(modifier: LockableModifier, atMs: Long) {
        val previous = tappedAtMs[modifier]
        tappedAtMs[modifier] = atMs
        when (holdOf(modifier)) {
            ModifierHold.OFF -> holds[modifier] = ModifierHold.ONCE
            ModifierHold.ONCE -> {
                if (previous != null && atMs - previous <= LOCK_WINDOW_MS) {
                    holds[modifier] = ModifierHold.LOCKED
                } else {
                    holds[modifier] = ModifierHold.OFF
                }
            }
            ModifierHold.LOCKED -> holds[modifier] = ModifierHold.OFF
        }
    }

    fun lock(modifier: LockableModifier) {
        holds[modifier] = ModifierHold.LOCKED
    }

    fun consume(): Set<LockableModifier> {
        val current = held
        for (modifier in current) {
            if (holds[modifier] == ModifierHold.ONCE) {
                holds[modifier] = ModifierHold.OFF
            }
        }
        return current
    }

    fun clear() {
        holds.clear()
        tappedAtMs.clear()
    }

    fun copy(): ModifierLock = ModifierLock(holds.toMutableMap(), tappedAtMs.toMutableMap())

    override fun equals(other: Any?): Boolean =
        other is ModifierLock && holds == other.holds && tappedAtMs == other.tappedAtMs

    override fun hashCode(): Int = 31 * holds.hashCode() + tappedAtMs.hashCode()

    companion object {
        const val LOCK_WINDOW_MS: Long = 350L
    }
}

sealed interface KeyBarItem {
    data class Modifier(val modifier: LockableModifier) : KeyBarItem
    data class Action(val action: TerminalAccessoryAction) : KeyBarItem
    data class Custom(val id: String, val label: String) : KeyBarItem

    val title: String
        get() = when (this) {
            is Modifier -> when (modifier) {
                LockableModifier.CONTROL -> "Ctrl"
                LockableModifier.ALT -> "Alt"
            }
            is Custom -> label
            is Action -> when (action) {
                TerminalAccessoryAction.ARROW_UP -> "↑"
                TerminalAccessoryAction.ARROW_DOWN -> "↓"
                TerminalAccessoryAction.ARROW_LEFT -> "←"
                TerminalAccessoryAction.ARROW_RIGHT -> "→"
                TerminalAccessoryAction.ENTER -> "↵"
                else -> action.label
            }
        }

    val identifier: String
        get() = when (this) {
            is Modifier -> "terminal-key-${modifier.rawValue}"
            is Action -> "terminal-key-${action.rawValue}"
            is Custom -> "terminal-key-custom-$id"
        }

    companion object {
        const val MODIFIER_SLOT: Int = 3

        val fullSet: List<KeyBarItem>
            get() = LockableModifier.entries.map(::Modifier) +
                TerminalAccessoryAction.entries
                    .filter { it != TerminalAccessoryAction.COMMAND_MODIFIER && !it.isToolAction }
                    .map(::Action)

        fun bar(
            actions: List<TerminalAccessoryAction> = TerminalAccessoryAction.defaultActions,
            customActions: List<TerminalCustomAction> = emptyList(),
            pinnedActions: List<TerminalAccessoryAction> = TerminalAccessoryAction.defaultPinnedActions,
        ): List<KeyBarItem> {
            val normalizedPinned = TerminalAccessoryAction.normalizePinnedActions(pinnedActions)
            val pinnedSet = normalizedPinned.toSet()
            val chosen = TerminalAccessoryAction.withRequiredDefaults(actions, excluding = pinnedSet)
                .filter { it != TerminalAccessoryAction.COMMAND_MODIFIER && it !in pinnedSet }
            val items = chosen.map(::Action).toMutableList<KeyBarItem>()
            val insertAt = minOf(MODIFIER_SLOT, items.size)
            items.add(insertAt, Modifier(LockableModifier.ALT))
            items.add(insertAt, Modifier(LockableModifier.CONTROL))
            val slots = (TerminalAccessoryAction.MAX_ACTIVE_ITEMS - chosen.size).coerceAtLeast(0)
            val customs = customActions
                .map { it.normalized() }
                .filter { it.isRunnable }
                .take(slots)
                .map { Custom(it.id, it.label) }
            items.addAll(customs)
            return items
        }
    }
}

data class KeyBarConfig(
    val actions: List<TerminalAccessoryAction> = TerminalAccessoryAction.defaultActions,
    val pinnedActions: List<TerminalAccessoryAction> = TerminalAccessoryAction.defaultPinnedActions,
    val customActions: List<TerminalCustomAction> = emptyList(),
) {
    fun normalizedPinned(): List<TerminalAccessoryAction> =
        TerminalAccessoryAction.normalizePinnedActions(pinnedActions)

    private fun normalizedActions(): List<TerminalAccessoryAction> {
        val pinnedSet = normalizedPinned().toSet()
        return TerminalAccessoryAction.withRequiredDefaults(actions, excluding = pinnedSet)
            .filter { it != TerminalAccessoryAction.COMMAND_MODIFIER && it !in pinnedSet }
    }

    fun items(): List<KeyBarItem> = KeyBarItem.bar(
        actions = actions,
        customActions = customActions,
        pinnedActions = pinnedActions,
    )

    fun reorderAction(fromIndex: Int, toIndex: Int): KeyBarConfig {
        val list = normalizedActions().toMutableList()
        if (fromIndex !in list.indices || toIndex !in list.indices || fromIndex == toIndex) {
            return withNormalized()
        }
        val moved = list.removeAt(fromIndex)
        list.add(toIndex, moved)
        return copy(actions = list, pinnedActions = normalizedPinned())
    }

    fun reorderBarItem(fromBarIndex: Int, toBarIndex: Int): KeyBarConfig {
        val rendered = items()
        if (fromBarIndex !in rendered.indices || toBarIndex !in rendered.indices || fromBarIndex == toBarIndex) {
            return this
        }
        val moving = rendered[fromBarIndex]
        if (moving !is KeyBarItem.Action) return this
        val actionPositions = rendered.mapIndexedNotNull { idx, item ->
            if (item is KeyBarItem.Action) idx else null
        }
        val fromActionIdx = actionPositions.indexOf(fromBarIndex)
        if (fromActionIdx < 0) return this
        val toActionIdx = actionPositions.indexOfFirst { it >= toBarIndex }
            .let { if (it < 0) actionPositions.lastIndex else it }
        return reorderAction(fromActionIdx, toActionIdx)
    }

    fun withPinnedActions(pinned: List<TerminalAccessoryAction>): KeyBarConfig {
        val normalized = TerminalAccessoryAction.normalizePinnedActions(pinned)
        val pinnedSet = normalized.toSet()
        val keptActions = TerminalAccessoryAction.withRequiredDefaults(actions, excluding = pinnedSet)
            .filter { it != TerminalAccessoryAction.COMMAND_MODIFIER && it !in pinnedSet }
        return copy(actions = keptActions, pinnedActions = normalized)
    }

    fun withNormalized(): KeyBarConfig {
        val normPinned = normalizedPinned()
        val normActions = normalizedActions()
        val normCustom = customActions.map { it.normalized() }.take(TerminalCustomAction.MAX_CUSTOM_ACTIONS)
        return KeyBarConfig(actions = normActions, pinnedActions = normPinned, customActions = normCustom)
    }
}
