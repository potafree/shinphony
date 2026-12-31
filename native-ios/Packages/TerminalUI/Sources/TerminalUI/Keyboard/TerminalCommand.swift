import Foundation
import ShinL10n

/// A ⌘ command the terminal registers with the system, so holding ⌘ lists
/// it in the shortcut overlay. Clipboard commands act on the terminal;
/// the rest go to the app through `TerminalKeyboard.onCommand`.
public enum TerminalCommand: Equatable, Hashable {
    case switchSession
    case previousSession
    case newSession
    case tool(Int)
    case closeSession
    case copy
    case paste
    case selectAll

    public static let toolCount = 5

    public static let all: [TerminalCommand] =
        [.switchSession, .previousSession, .newSession]
        + (1 ... toolCount).map { .tool($0) }
        + [.closeSession, .copy, .paste, .selectAll]

    /// The key the command is bound to, with ⌘ and nothing else.
    public var input: String {
        switch self {
        case .switchSession: return "k"
        case .previousSession: return "["
        case .newSession: return "n"
        case let .tool(index): return String(index)
        case .closeSession: return "w"
        case .copy: return "c"
        case .paste: return "v"
        case .selectAll: return "a"
        }
    }

    public var title: String {
        switch self {
        case .switchSession: return L10n.TerminalKit.cmdSwitchSession
        case .previousSession: return L10n.TerminalKit.cmdPreviousSession
        case .newSession: return L10n.TerminalKit.cmdNewSession
        case let .tool(index): return L10n.TerminalKit.cmdToolN(index)
        case .closeSession: return L10n.TerminalKit.cmdCloseSession
        case .copy: return L10n.Common.copy
        case .paste: return L10n.Common.paste
        case .selectAll: return L10n.Common.selectAll
        }
    }

    public var isClipboard: Bool {
        switch self {
        case .copy, .paste, .selectAll: return true
        default: return false
        }
    }

    /// The command a hardware chord asks for: ⌘ alone (no Ctrl, Alt or
    /// Shift) plus the bound key.
    public static func matching(_ key: HardwareKey) -> TerminalCommand? {
        let others = HardwareKey.shiftFlag | HardwareKey.controlFlag | HardwareKey.alternateFlag
        guard key.modifierFlags & HardwareKey.commandFlag != 0, key.modifierFlags & others == 0 else { return nil }
        let input = key.characters.lowercased()
        return all.first { $0.input == input }
    }
}
