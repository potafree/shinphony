import Foundation

public struct TerminalShortcutModifiers: Equatable, Sendable {
    public var control: Bool
    public var alt: Bool
    public var shift: Bool
    public var meta: Bool

    public init(control: Bool = false, alt: Bool = false, shift: Bool = false, meta: Bool = false) {
        self.control = control
        self.alt = alt
        self.shift = shift
        self.meta = meta
    }

    public var hasAny: Bool {
        return control || alt || shift || meta
    }

    public var xtermModifierCode: Int {
        return 1 + (shift ? 1 : 0) + (alt ? 2 : 0) + (control ? 4 : 0) + (meta ? 8 : 0)
    }

    public func displayLabel(_ keyLabel: String) -> String {
        var parts: [String] = []
        if control { parts.append("Ctrl") }
        if alt { parts.append("Alt") }
        if shift { parts.append("Shift") }
        if meta { parts.append("Cmd") }
        parts.append(keyLabel)
        return parts.joined(separator: "+")
    }
}

extension TerminalShortcutModifiers: Codable {
    private enum CodingKeys: String, CodingKey {
        case control
        case alt
        case alternate
        case shift
        case meta
        case command
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let control = (try? container.decodeIfPresent(Bool.self, forKey: .control)) ?? nil
        let alt = (try? container.decodeIfPresent(Bool.self, forKey: .alt)) ?? nil
        let alternate = (try? container.decodeIfPresent(Bool.self, forKey: .alternate)) ?? nil
        let shift = (try? container.decodeIfPresent(Bool.self, forKey: .shift)) ?? nil
        let meta = (try? container.decodeIfPresent(Bool.self, forKey: .meta)) ?? nil
        let command = (try? container.decodeIfPresent(Bool.self, forKey: .command)) ?? nil
        self.init(
            control: control == true,
            alt: alt == true || alternate == true,
            shift: shift == true,
            meta: meta == true || command == true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(control, forKey: .control)
        try container.encode(alt, forKey: .alt)
        try container.encode(shift, forKey: .shift)
        try container.encode(meta, forKey: .meta)
    }
}

public enum TerminalShortcutKey: String, Equatable, Sendable, Codable, CaseIterable {
    case a
    case b
    case c
    case d
    case e
    case f
    case g
    case h
    case i
    case j
    case k
    case l
    case m
    case n
    case o
    case p
    case q
    case r
    case s
    case t
    case u
    case v
    case w
    case x
    case y
    case z
    case digit0
    case digit1
    case digit2
    case digit3
    case digit4
    case digit5
    case digit6
    case digit7
    case digit8
    case digit9
    case space
    case minus
    case equal
    case bracketLeft
    case bracketRight
    case backslash
    case semicolon
    case quote
    case comma
    case period
    case slash
    case backtick
    case escape
    case tab
    case enter
    case backspace
    case delete
    case insert
    case home
    case end
    case pageUp
    case pageDown
    case arrowUp
    case arrowDown
    case arrowLeft
    case arrowRight
    case f1
    case f2
    case f3
    case f4
    case f5
    case f6
    case f7
    case f8
    case f9
    case f10
    case f11
    case f12

    public static func byName(_ name: String?) -> TerminalShortcutKey? {
        guard let name else { return nil }
        let mapped = name == "backquote" ? "backtick" : name
        return TerminalShortcutKey(rawValue: mapped)
    }

    public var label: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .c: return "C"
        case .d: return "D"
        case .e: return "E"
        case .f: return "F"
        case .g: return "G"
        case .h: return "H"
        case .i: return "I"
        case .j: return "J"
        case .k: return "K"
        case .l: return "L"
        case .m: return "M"
        case .n: return "N"
        case .o: return "O"
        case .p: return "P"
        case .q: return "Q"
        case .r: return "R"
        case .s: return "S"
        case .t: return "T"
        case .u: return "U"
        case .v: return "V"
        case .w: return "W"
        case .x: return "X"
        case .y: return "Y"
        case .z: return "Z"
        case .digit0: return "0"
        case .digit1: return "1"
        case .digit2: return "2"
        case .digit3: return "3"
        case .digit4: return "4"
        case .digit5: return "5"
        case .digit6: return "6"
        case .digit7: return "7"
        case .digit8: return "8"
        case .digit9: return "9"
        case .space: return "Space"
        case .minus: return "-"
        case .equal: return "="
        case .bracketLeft: return "["
        case .bracketRight: return "]"
        case .backslash: return "\\"
        case .semicolon: return ";"
        case .quote: return "'"
        case .comma: return ","
        case .period: return "."
        case .slash: return "/"
        case .backtick: return "`"
        case .escape: return "Esc"
        case .tab: return "Tab"
        case .enter: return "Enter"
        case .backspace: return "Backspace"
        case .delete: return "Delete"
        case .insert: return "Insert"
        case .home: return "Home"
        case .end: return "End"
        case .pageUp: return "Page Up"
        case .pageDown: return "Page Down"
        case .arrowUp: return "Up"
        case .arrowDown: return "Down"
        case .arrowLeft: return "Left"
        case .arrowRight: return "Right"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .f5: return "F5"
        case .f6: return "F6"
        case .f7: return "F7"
        case .f8: return "F8"
        case .f9: return "F9"
        case .f10: return "F10"
        case .f11: return "F11"
        case .f12: return "F12"
        }
    }

    public var literal: String? {
        switch self {
        case .a: return "a"
        case .b: return "b"
        case .c: return "c"
        case .d: return "d"
        case .e: return "e"
        case .f: return "f"
        case .g: return "g"
        case .h: return "h"
        case .i: return "i"
        case .j: return "j"
        case .k: return "k"
        case .l: return "l"
        case .m: return "m"
        case .n: return "n"
        case .o: return "o"
        case .p: return "p"
        case .q: return "q"
        case .r: return "r"
        case .s: return "s"
        case .t: return "t"
        case .u: return "u"
        case .v: return "v"
        case .w: return "w"
        case .x: return "x"
        case .y: return "y"
        case .z: return "z"
        case .digit0: return "0"
        case .digit1: return "1"
        case .digit2: return "2"
        case .digit3: return "3"
        case .digit4: return "4"
        case .digit5: return "5"
        case .digit6: return "6"
        case .digit7: return "7"
        case .digit8: return "8"
        case .digit9: return "9"
        case .space: return " "
        case .minus: return "-"
        case .equal: return "="
        case .bracketLeft: return "["
        case .bracketRight: return "]"
        case .backslash: return "\\"
        case .semicolon: return ";"
        case .quote: return "'"
        case .comma: return ","
        case .period: return "."
        case .slash: return "/"
        case .backtick: return "`"
        case .escape, .tab, .enter, .backspace, .delete, .insert, .home, .end, .pageUp, .pageDown, .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12:
            return nil
        }
    }

    public var shiftedLiteral: String? {
        switch self {
        case .digit0: return ")"
        case .digit1: return "!"
        case .digit2: return "@"
        case .digit3: return "#"
        case .digit4: return "$"
        case .digit5: return "%"
        case .digit6: return "^"
        case .digit7: return "&"
        case .digit8: return "*"
        case .digit9: return "("
        case .minus: return "_"
        case .equal: return "+"
        case .bracketLeft: return "{"
        case .bracketRight: return "}"
        case .backslash: return "|"
        case .semicolon: return ":"
        case .quote: return "\""
        case .comma: return "<"
        case .period: return ">"
        case .slash: return "?"
        case .backtick: return "~"
        default: return nil
        }
    }

    public var action: TerminalAccessoryAction? {
        switch self {
        case .escape: return .escape
        case .tab: return .tab
        case .enter: return .enter
        case .backspace: return .backspace
        case .delete: return .delete
        case .insert: return .insert
        case .home: return .home
        case .end: return .end
        case .pageUp: return .pageUp
        case .pageDown: return .pageDown
        case .arrowUp: return .arrowUp
        case .arrowDown: return .arrowDown
        case .arrowLeft: return .arrowLeft
        case .arrowRight: return .arrowRight
        case .f1: return .f1
        case .f2: return .f2
        case .f3: return .f3
        case .f4: return .f4
        case .f5: return .f5
        case .f6: return .f6
        case .f7: return .f7
        case .f8: return .f8
        case .f9: return .f9
        case .f10: return .f10
        case .f11: return .f11
        case .f12: return .f12
        default: return nil
        }
    }

    public var controlCode: Int? {
        switch self {
        case .space: return 0
        case .bracketLeft: return 0x1b
        case .bracketRight: return 0x1d
        case .backslash: return 0x1c
        default: return nil
        }
    }

    public var shiftedControlCode: Int? {
        switch self {
        case .minus: return 0x1f
        default: return nil
        }
    }

    public func sequence(_ modifiers: TerminalShortcutModifiers) -> String {
        let base = baseSequence(modifiers)
        if base.isEmpty { return "" }
        if literal != nil && (modifiers.alt || modifiers.meta) {
            return "\u{1b}" + base
        }
        return base
    }

    private func baseSequence(_ modifiers: TerminalShortcutModifiers) -> String {
        if let controlSequence = controlSequence(modifiers) {
            return controlSequence
        }
        if let action {
            if let modified = modifiedSpecialSequence(modifiers) {
                return modified
            }
            if modifiers.shift && self == .tab {
                return TerminalAccessoryAction.shiftTab.sequence()
            }
            return action.sequence()
        }
        if modifiers.shift, let shiftedLiteral {
            return shiftedLiteral
        }
        return literal ?? ""
    }

    private func controlSequence(_ modifiers: TerminalShortcutModifiers) -> String? {
        guard modifiers.control else { return nil }
        if let literal, let scalar = literal.unicodeScalars.first, scalar.value >= 0x61 && scalar.value <= 0x7a {
            return String(UnicodeScalar(scalar.value & 0x1f)!)
        }
        let control = modifiers.shift && shiftedControlCode != nil ? shiftedControlCode : controlCode
        guard let control, let scalar = UnicodeScalar(control) else { return nil }
        return String(scalar)
    }

    private func modifiedSpecialSequence(_ modifiers: TerminalShortcutModifiers) -> String? {
        if !modifiers.hasAny || self == .escape || self == .enter { return nil }
        let code = modifiers.xtermModifierCode
        switch self {
        case .tab where modifiers.shift && !modifiers.control && !modifiers.alt:
            return TerminalAccessoryAction.shiftTab.sequence()
        case .arrowUp: return "\u{1b}[1;\(code)A"
        case .arrowDown: return "\u{1b}[1;\(code)B"
        case .arrowRight: return "\u{1b}[1;\(code)C"
        case .arrowLeft: return "\u{1b}[1;\(code)D"
        case .home: return "\u{1b}[1;\(code)H"
        case .end: return "\u{1b}[1;\(code)F"
        case .insert: return "\u{1b}[2;\(code)~"
        case .delete: return "\u{1b}[3;\(code)~"
        case .pageUp: return "\u{1b}[5;\(code)~"
        case .pageDown: return "\u{1b}[6;\(code)~"
        case .f1: return "\u{1b}[1;\(code)P"
        case .f2: return "\u{1b}[1;\(code)Q"
        case .f3: return "\u{1b}[1;\(code)R"
        case .f4: return "\u{1b}[1;\(code)S"
        case .f5: return "\u{1b}[15;\(code)~"
        case .f6: return "\u{1b}[17;\(code)~"
        case .f7: return "\u{1b}[18;\(code)~"
        case .f8: return "\u{1b}[19;\(code)~"
        case .f9: return "\u{1b}[20;\(code)~"
        case .f10: return "\u{1b}[21;\(code)~"
        case .f11: return "\u{1b}[23;\(code)~"
        case .f12: return "\u{1b}[24;\(code)~"
        default: return nil
        }
    }
}
