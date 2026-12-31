import Foundation
import ShinL10n

public enum TerminalAccessoryAction: String, Equatable, Sendable, Codable, CaseIterable {
    case escape
    case tab
    case shiftTab
    case enter
    case space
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
    case ctrlC
    case ctrlD
    case ctrlZ
    case ctrlL
    case ctrlA
    case ctrlE
    case ctrlK
    case ctrlU
    case commandModifier
    case tmux
    case paste
    case switcher
    case attach
    case voice

    public static let maxActiveItems = 28
    public static let maxPinnedItems = 3

    /// Default right-pinned tools/keys (DESIGN.md › Key Bar): Switcher, Voice, Return (<= 140 pt on default icons).
    public static let defaultPinnedActions: [TerminalAccessoryAction] = [.switcher, .voice, .enter]

    /// F1 (#751, user decision 2026-12-18; updated 2026-12-25): Esc, Tab and Paste lead, so Paste is on a phone's
    /// first screen (the key bar puts Ctrl and Alt after them), followed immediately by Attach, then arrows and Ctrl+C.
    public static let defaultActions: [TerminalAccessoryAction] = [
        .escape, .tab, .paste, .attach, .arrowUp, .arrowDown, .arrowLeft, .arrowRight, .ctrlC, .ctrlD, .ctrlZ, .ctrlL,
        .backspace, .home, .end, .pageUp, .pageDown, .tmux,
    ]

    /// The default order before F1 (#751); the Dart app still writes it on reset.
    public static let legacyDefaultActions: [TerminalAccessoryAction] = [
        .tmux, .pageUp, .pageDown, .escape, .tab, .arrowUp, .arrowDown, .arrowLeft,
        .arrowRight, .backspace, .ctrlC, .ctrlD, .ctrlZ, .paste, .ctrlL, .home, .end,
    ]

    public static let requiredDefaultActions: [TerminalAccessoryAction] = [.tmux, .pageUp, .pageDown]

    public static func withRequiredDefaults(
        _ actions: [TerminalAccessoryAction],
        excluding satisfied: Set<TerminalAccessoryAction> = []
    ) -> [TerminalAccessoryAction] {
        var result = normalizeActiveActions(actions.filter { !satisfied.contains($0) })
        let needed = requiredDefaultActions.filter { !satisfied.contains($0) }
        for (index, action) in needed.enumerated() {
            if result.contains(action) { continue }
            result.insert(action, at: min(max(index, 0), result.count))
        }
        if result.count <= maxActiveItems { return result }
        for (index, action) in needed.enumerated() {
            if let current = result.firstIndex(of: action), current < maxActiveItems {
                continue
            }
            if let current = result.firstIndex(of: action) {
                result.remove(at: current)
            }
            result.insert(action, at: min(max(index, 0), result.count))
        }
        return Array(result.prefix(maxActiveItems))
    }

    public static func normalizePinnedActions(_ actions: [TerminalAccessoryAction]) -> [TerminalAccessoryAction] {
        var seen = Set<TerminalAccessoryAction>()
        var result: [TerminalAccessoryAction] = []
        for action in actions where action != .commandModifier && !seen.contains(action) {
            seen.insert(action)
            result.append(action)
            if result.count == maxPinnedItems { break }
        }
        return result
    }

    public var isToolAction: Bool {
        self == .switcher || self == .attach || self == .voice
    }

    public static func normalizeActiveActions(_ actions: [TerminalAccessoryAction]) -> [TerminalAccessoryAction] {
        var seen = Set<TerminalAccessoryAction>()
        var result: [TerminalAccessoryAction] = []
        for action in actions where !seen.contains(action) {
            seen.insert(action)
            result.append(action)
            if result.count == maxActiveItems { break }
        }
        return result
    }

    public var label: String {
        switch self {
        case .escape: return "Esc"
        case .tab: return "Tab"
        case .shiftTab: return "Shift+Tab"
        case .enter: return "Enter"
        case .space: return "Space"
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
        case .ctrlC: return "Ctrl+C"
        case .ctrlD: return "Ctrl+D"
        case .ctrlZ: return "Ctrl+Z"
        case .ctrlL: return "Ctrl+L"
        case .ctrlA: return "Ctrl+A"
        case .ctrlE: return "Ctrl+E"
        case .ctrlK: return "Ctrl+K"
        case .ctrlU: return "Ctrl+U"
        case .commandModifier: return "Cmd"
        case .tmux: return "tmux"
        case .paste: return L10n.Models.keyPaste
        case .switcher: return L10n.Models.keySwitcher
        case .attach: return L10n.Models.keyAttach
        case .voice: return L10n.Models.keyVoice
        }
    }

    public func sequence(tmuxPrefix: String? = nil) -> String {
        switch self {
        case .escape: return "\u{1b}"
        case .tab: return "\t"
        case .shiftTab: return "\u{1b}[Z"
        case .enter: return "\r"
        case .space: return " "
        case .backspace: return "\u{7f}"
        case .delete: return "\u{1b}[3~"
        case .insert: return "\u{1b}[2~"
        case .home: return "\u{1b}[H"
        case .end: return "\u{1b}[F"
        case .pageUp: return "\u{1b}[5~"
        case .pageDown: return "\u{1b}[6~"
        case .arrowUp: return "\u{1b}[A"
        case .arrowDown: return "\u{1b}[B"
        case .arrowRight: return "\u{1b}[C"
        case .arrowLeft: return "\u{1b}[D"
        case .f1: return "\u{1b}OP"
        case .f2: return "\u{1b}OQ"
        case .f3: return "\u{1b}OR"
        case .f4: return "\u{1b}OS"
        case .f5: return "\u{1b}[15~"
        case .f6: return "\u{1b}[17~"
        case .f7: return "\u{1b}[18~"
        case .f8: return "\u{1b}[19~"
        case .f9: return "\u{1b}[20~"
        case .f10: return "\u{1b}[21~"
        case .f11: return "\u{1b}[23~"
        case .f12: return "\u{1b}[24~"
        case .ctrlC: return "\u{03}"
        case .ctrlD: return "\u{04}"
        case .ctrlZ: return "\u{1a}"
        case .ctrlL: return "\u{0c}"
        case .ctrlA: return "\u{01}"
        case .ctrlE: return "\u{05}"
        case .ctrlK: return "\u{0b}"
        case .ctrlU: return "\u{15}"
        case .commandModifier: return ""
        case .tmux: return Self.tmuxCopyModeSequence(tmuxPrefix)
        case .paste, .switcher, .attach, .voice: return ""
        }
    }

    public var shortcutKey: TerminalShortcutKey? {
        switch self {
        case .escape: return .escape
        case .tab, .shiftTab: return .tab
        case .enter: return .enter
        case .space: return .space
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
        case .ctrlC: return .c
        case .ctrlD: return .d
        case .ctrlZ: return .z
        case .ctrlL: return .l
        case .ctrlA: return .a
        case .ctrlE: return .e
        case .ctrlK: return .k
        case .ctrlU: return .u
        case .commandModifier, .tmux, .paste, .switcher, .attach, .voice: return nil
        }
    }

    public var intrinsicModifiers: TerminalShortcutModifiers {
        switch self {
        case .shiftTab:
            return TerminalShortcutModifiers(shift: true)
        case .ctrlC, .ctrlD, .ctrlZ, .ctrlL, .ctrlA, .ctrlE, .ctrlK, .ctrlU:
            return TerminalShortcutModifiers(control: true)
        default:
            return TerminalShortcutModifiers()
        }
    }

    public func modifiedSequence(_ modifiers: TerminalShortcutModifiers) -> String? {
        guard let key = shortcutKey else { return nil }
        let intrinsic = intrinsicModifiers
        return key.sequence(TerminalShortcutModifiers(
            control: modifiers.control || intrinsic.control,
            alt: modifiers.alt || intrinsic.alt,
            shift: modifiers.shift || intrinsic.shift,
            meta: modifiers.meta || intrinsic.meta
        ))
    }

    public static func byName(_ name: String?) -> TerminalAccessoryAction? {
        guard let name else { return nil }
        return TerminalAccessoryAction(rawValue: name)
    }

    public static func tmuxPrefixSequence(_ rawValue: String?) -> String {
        let value = (rawValue ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.isEmpty { return "\u{02}" }
        if value == "none" || value == "off" || value == "disabled" { return "" }
        if value == "esc" || value == "escape" { return "\u{1b}" }
        if value == "tab" { return "\t" }
        let prefixes = ["ctrl+", "ctrl-", "control+", "control-", "c-", "^"]
        for prefix in prefixes where value.hasPrefix(prefix) {
            let suffix = value.dropFirst(prefix.count)
            if suffix.isEmpty { return "\u{02}" }
            guard let scalar = suffix.unicodeScalars.first, let char = UnicodeScalar(scalar.value & 0x1f) else {
                return "\u{02}"
            }
            return String(char)
        }
        return value
    }

    public static func tmuxCopyModeSequence(_ rawValue: String?) -> String {
        let prefix = tmuxPrefixSequence(rawValue)
        return prefix.isEmpty ? "" : prefix + "["
    }
}
