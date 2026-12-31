import Foundation
import ShinL10n
import ShinModels
import TerminalCore

public enum LastOutputAnswer: Equatable, Sendable {
    case copy(String)
    case unavailable(String)
}

/// Copy Last Output from the session menu: the output of the last command the shell marked (OSC 133), or why there
/// is none.
public enum LastOutputCopy {
    public static var otherScreenReason: String { L10n.Wiring.lastOutputOtherScreen }
    public static var noMarksReason: String { L10n.Wiring.lastOutputNoMarks }

    public static func answer(_ terminal: Terminal) -> LastOutputAnswer {
        if terminal.mode(DecMode.altScreen) { return .unavailable(otherScreenReason) }
        guard let text = try? terminal.lastCommandOutputText() else { return .unavailable(noMarksReason) }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0.reversed().drop { $0 == " " }.reversed()) }
        var trimmed = lines
        while trimmed.last?.isEmpty == true { trimmed.removeLast() }
        return .copy(trimmed.joined(separator: "\n"))
    }
}

public enum SessionOpening {
    /// A Rex block keeps its own screen; opening it here takes the terminal from wherever it is shown, so the person
    /// confirms first.
    public static func asksBeforeTakingTheTerminal(_ target: RemoteSessionTarget?) -> Bool {
        target?.manager == .rex
    }
}
