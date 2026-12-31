import Foundation
import ShinRouting

/// A question the agent asked (Codex request_user_input, Claude
/// AskUserQuestion), from the push's v2 details. The hook lists options as
/// "1. label" lines in the body. Port of Dart `TaskQuestion`.
public struct TaskQuestion: Equatable, Sendable {
    public var text: String
    public var options: [String]
    /// Set only for several questions: their list, shown as is.
    public var body: String

    public init(text: String, options: [String], body: String = "") {
        self.text = text
        self.options = options
        self.body = body
    }

    public var multiple: Bool { !body.isEmpty }

    private static func isUnsafe(_ value: String) -> Bool {
        value.unicodeScalars.contains { s in
            (0x00...0x08).contains(s.value) || (0x0B...0x1F).contains(s.value)
                || s.value == 0x7F || (0x202A...0x202E).contains(s.value)
                || (0x2066...0x2069).contains(s.value)
        }
    }

    public static func parse(details: [String: Any]?) -> TaskQuestion? {
        guard let details, details["category"] as? String == "question" else { return nil }
        let bodyValue = details["body"] ?? ""
        guard let title = details["title"] as? String, let body = bodyValue as? String else { return nil }
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.utf16.count <= 400, !isUnsafe(text) else { return nil }
        // "2 questions": the body lists questions, not options. Codex asks them
        // one by one in the terminal; no quick answer from here.
        if text.range(of: "^\\d+ questions$", options: .regularExpression) != nil {
            return TaskQuestion(text: text, options: [], body: body.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        var options: [String] = []
        for rawLine in body.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(rawLine).trimmingCharacters(in: .whitespaces)
            // Numbered from 1: the digit run before the first ". " is the number,
            // everything after it is the label.
            let digits = line.prefix(while: { $0.isNumber })
            guard (1...2).contains(digits.count), let number = Int(digits),
                  line[digits.endIndex...].hasPrefix(". "),
                  number == options.count + 1
            else { break }
            let label = String(line[line.index(digits.endIndex, offsetBy: 2)...])
                .trimmingCharacters(in: .whitespaces)
            guard !label.isEmpty, !isUnsafe(label) else { break }
            options.append(label)
        }
        return TaskQuestion(text: text, options: Array(options.prefix(9)))
    }
}

/// The question a push payload carries, or nil. Only an attention push can
/// carry one: the blocked state is what `status=attention` +
/// `category=question` means on the wire.
public func taskQuestion(fromPushPayload payload: [String: Any]) -> TaskQuestion? {
    guard payload["status"] as? String == "attention" else { return nil }
    return TaskQuestion.parse(details: payload["details"] as? [String: Any])
}

/// Agents whose question stays readable but whose answer is never acted
/// on: they have no verified answer route into their pane this iteration
/// (Dart `agentsWithoutAnswerRoute`).
public let agentsWithoutAnswerRoute: Set<String> = ["agy", "rex"]

/// The option tapped on the Live Activity (`answer`, 1-based), kept only
/// when the question has that option and the agent has an answer route.
/// Port of the Dart tap parse.
public func liveActivityAnswer(fromPushPayload payload: [String: Any]) -> Int? {
    let agent = (payload["details"] as? [String: Any])?["agent"] as? String
    // An answer attributed to an agent without an answer route is never
    // acted on; an unnamed agent keeps the old behaviour.
    guard agent.map(agentsWithoutAnswerRoute.contains) != true,
          let question = taskQuestion(fromPushPayload: payload),
          let answer = payload["answer"] as? Int,
          answer >= 1, answer <= question.options.count
    else { return nil }
    return answer
}

/// The answer to an agent's question: an option (0-based) or free text.
/// Port of Dart `TaskQuestionAnswer`.
public enum TaskQuestionAnswer: Equatable, Sendable {
    case option(Int)
    case text(String)

    /// What to type into the agent's terminal. Codex request_user_input and
    /// Claude AskUserQuestion pick an option with its digit; free text is
    /// pasted (so a leading digit is not taken as an option), then Enter.
    public func typeInto(textInput: (String) -> Void, paste: (String) -> Void) {
        switch self {
        case let .option(index):
            textInput("\(index + 1)")
        case let .text(text):
            paste(text)
            textInput("\r")
        }
    }
}

/// Whether the panel can type an answer into the agent's pane now (F3).
/// The panel follows the tab live; NR-99 supplies the provider.
public enum QuestionAvailability: Sendable, Equatable, CaseIterable {
    /// The agent's tab is its own pane and connected.
    case answerable
    /// The agent's tab is on its way up.
    case connecting
    /// The agent's tab needs Face ID (or a password) before it connects.
    case unlock
    /// The agent's tab is not connected and nothing is in flight.
    case reconnect
    /// No tab is the agent's pane: the user answers in the terminal.
    case elsewhere
}

/// The panel's state for the agent's tab: pure, so the rule has one place.
/// Port of Dart `decideQuestionAvailability`.
public func decideQuestionAvailability(
    onPane: Bool, connected: Bool, connecting: Bool, needsUnlock: Bool
) -> QuestionAvailability {
    if !onPane { return .elsewhere }
    if connected { return .answerable }
    if connecting { return .connecting }
    return needsUnlock ? .unlock : .reconnect
}

/// Whether a tap's destination put the user on the agent's own pane: the
/// pane the tap opened, or the open tab already on the route's (or the
/// inventory's) pane. The host's front tab without a route is not (F3).
/// Port of Dart `tapLandsOnAgentPane`.
public func tapLandsOnAgentPane(_ destination: RouteDestination) -> Bool {
    if destination.route != nil { return true }
    let reason = destination.reason
    return reason == .decideFrontRoute || reason == .decideFrontPane
}
