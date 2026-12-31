import Foundation

/// A Rex Program Status push (port of the Rex parts of Dart
/// `TaskPushContext.fromRoute`, `agentsWithoutAnswerRoute` and
/// `needsYouSubject`). A program in Rex is often not an agent (a build,
/// terraform): it is named by the program Rex reports.
public struct RexProgramStatus: Equatable, Sendable {
    public static let agent = "rex"
    public static let unnamedSubject = "A program in Rex"

    public let category: String?
    public let status: String
    public let program: String?
    public let event: String
    public let pane: RexTarget

    public init?(status: String, details: [String: Any]) {
        guard details["agent"] as? String == Self.agent,
              let route = details["route"] as? [String: Any],
              let pane = Self.pane(route: route),
              let event = Self.event(route) else {
            return nil
        }
        self.category = details["category"] as? String
        self.status = status
        self.program = RexProvider.safeMetadata(details["project"], max: 120)
        self.event = event
        self.pane = pane
    }

    public var title: String { Self.subject(program: program) }
    public var headline: String { "\(title) needs you" }
    public var acceptsAnswer: Bool { Self.acceptsAnswer(agent: Self.agent) }

    public var needsYou: Bool {
        switch category {
        case "approval_required", "question": return true
        case nil: return status == "attention"
        default: return false
        }
    }

    public static func subject(program: String?) -> String {
        let name = program?.trimmingCharacters(in: .whitespaces) ?? ""
        return name.isEmpty ? unnamedSubject : name
    }

    /// A quick answer is typed into the agent's own pane; Rex has no
    /// verified answer route, so an answer attributed to it is never typed.
    public static func acceptsAnswer(agent: String) -> Bool {
        !["agy", Self.agent].contains(agent)
    }

    static let identifierPattern = "^[A-Za-z0-9_-]{1,64}$"

    static func event(_ route: [String: Any]) -> String? {
        guard let event = (route["eventId"] ?? route["route"]) as? String,
              RexTarget.matches(event, identifierPattern) else { return nil }
        return event
    }

    /// The pane a Rex route names. A Live Activity route trimmed to its
    /// `window` names only the block; a full route's `rex` identity must
    /// agree with it.
    public static func pane(route: [String: Any]) -> RexTarget? {
        guard route["multiplexer"] as? String == agent, event(route) != nil,
              let window = route["window"] as? String,
              RexTarget.matches(window, RexTarget.blockPattern) else {
            return nil
        }
        guard let identity = route["rex"], !(identity is NSNull) else { return RexTarget(block: window) }
        guard let identity = identity as? [String: Any],
              identity["block"] as? String == window,
              let instance = identity["instance"] as? String,
              RexTarget.matches(instance, RexTarget.uuidPattern),
              let session = identity["session"] as? String,
              RexTarget.matches(session, RexTarget.sessionPattern) else {
            return nil
        }
        return RexTarget(block: window, instanceId: instance, sessionId: session)
    }
}
