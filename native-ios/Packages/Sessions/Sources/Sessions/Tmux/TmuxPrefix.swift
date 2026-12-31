import Foundation

/// tmux prefix-key sequences. Port of Dart
/// `TerminalAccessoryAction.tmuxPrefixSequence` / `tmuxCopyModeSequence`
/// (lib/src/models.dart) and the batch helpers in lib/src/terminal_tmux.dart.
/// The configured prefix defaults to Ctrl-B (tmux's own default); `none`,
/// `off` and `disabled` turn prefix sending off entirely.
public enum TmuxPrefix {
    public static let defaultSequence = "\u{02}"

    public static func sequence(_ raw: String?) -> String {
        let value = (raw ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        if value.isEmpty { return defaultSequence }
        if value == "none" || value == "off" || value == "disabled" { return "" }
        if value == "esc" || value == "escape" { return "\u{1b}" }
        if value == "tab" { return "\t" }
        for prefix in ["ctrl+", "ctrl-", "control+", "control-", "c-", "^"] {
            guard value.hasPrefix(prefix) else { continue }
            let suffix = value.dropFirst(prefix.count)
            guard let first = suffix.unicodeScalars.first else { return defaultSequence }
            guard let scalar = UnicodeScalar(first.value & 0x1f) else {
                return defaultSequence
            }
            return String(scalar)
        }
        return value
    }

    public static func copyModeSequence(_ raw: String?) -> String {
        let prefix = sequence(raw)
        return prefix.isEmpty ? "" : "\(prefix)["
    }

    public static func commandPromptSequence(_ raw: String?) -> String? {
        let prefix = sequence(raw)
        return prefix.isEmpty ? nil : "\(prefix):"
    }

    public static func windowSelectSequence(
        _ raw: String?, windowIndex: String
    ) -> String? {
        let prefix = sequence(raw)
        guard !prefix.isEmpty, !windowIndex.isEmpty else { return nil }
        return "\(prefix)\(windowIndex)"
    }

    /// `<prefix>:send-keys -X -N <steps> scroll-up\r` — the out-of-band batch
    /// form typed through the tmux command prompt.
    public static func batchScrollSequence(
        _ raw: String?, scrollUp: Bool, steps: Int
    ) -> String? {
        guard steps > 0 else { return nil }
        let prefix = sequence(raw)
        guard !prefix.isEmpty else { return nil }
        let command = scrollUp ? "scroll-up" : "scroll-down"
        return "\(prefix):send-keys -X -N \(steps) \(command)\r"
    }

    public static func batchScrollCommand(scrollUp: Bool, steps: Int) -> String? {
        guard steps > 0 else { return nil }
        let command = scrollUp ? "scroll-up" : "scroll-down"
        return "send-keys -X -N \(steps) \(command)\r"
    }

    /// Repeated Ctrl-K (up) / Ctrl-J (down) copy-mode keys, one per line.
    public static func keyScrollSequence(scrollUp: Bool, steps: Int) -> String? {
        guard steps > 0 else { return nil }
        return String(repeating: scrollUp ? "\u{0b}" : "\u{0a}", count: steps)
    }
}

public enum TmuxMouseEncoding: Sendable {
    case sgr
    case urxvt
    case x10
    case utf8
}

/// Native wheel reports sent to a mouse-aware application (or forwarded by
/// tmux). Port of Dart `tmuxNativeWheelSequence`.
public enum TmuxNativeWheel {
    public static func sequence(
        scrollUp: Bool, column: Int, row: Int, encoding: TmuxMouseEncoding
    ) -> String {
        let button = scrollUp ? 64 : 65
        let x = column + 1
        let y = row + 1
        switch encoding {
        case .sgr:
            return "\u{1b}[<\(button);\(x);\(y)M"
        case .urxvt:
            return "\u{1b}[\(32 + button);\(x);\(y)M"
        case .x10, .utf8:
            func byte(_ value: Int) -> String {
                guard let scalar = UnicodeScalar(32 + value) else { return "" }
                return String(scalar)
            }
            return "\u{1b}[M\(byte(button))\(byte(x))\(byte(y))"
        }
    }
}
