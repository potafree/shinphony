import Foundation
import ShinL10n

public struct AgentPushInput: Equatable, Sendable {
    public var hostId: String
    public var eventId: String
    public var status: String
    public var project: String?
    public var questionText: String?
    public var agent: String?
    public var context: AgentRouteContext?
    public var category: String?
    public var session: String?
    public var at: Date?
    /// The notification's own line (NR-99c): Home shows it under the session when no question is asked.
    public var body: String?

    public init(
        hostId: String, eventId: String, status: String, project: String? = nil,
        questionText: String? = nil, agent: String? = nil, context: AgentRouteContext? = nil,
        category: String? = nil, session: String? = nil, at: Date? = nil, body: String? = nil
    ) {
        self.hostId = hostId
        self.eventId = eventId
        self.status = status
        self.project = project
        self.questionText = questionText
        self.agent = agent
        self.context = context
        self.category = category
        self.session = session
        self.at = at
        self.body = body
    }

    public var statusTitle: String {
        switch status {
        case "completed": return L10n.Inventory.taskCompleted
        case "failed": return L10n.Inventory.taskFailed
        default: return L10n.Inventory.taskNeedsAttention
        }
    }
}

public func agentStateOfPush(category: String?, status: String) -> AgentState {
    switch category {
    case "question": return .question
    case "approval_required": return .approval
    case "task_started", "tool_running", "tool_finished": return .working
    case "task_complete": return .done
    case "error", "task_failed", "failed": return .failed
    case "session_started", "session_ended": return .idle
    default:
        switch status {
        case "attention": return .approval
        case "failed": return .failed
        default: return .done
        }
    }
}

public func agentConversationFromPush(_ tap: AgentPushInput, planRoute: AgentRouteContext? = nil, now: Date? = nil) -> AgentConversation {
    let route = planRoute ?? tap.context
    let state: AgentState = tap.questionText != nil ? .question : agentStateOfPush(category: tap.category, status: tap.status)
    let routeTitle = (route?.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let rexProgram = tap.agent == "rex" ? tap.project : nil
    return AgentConversation(
        id: "p_\(tap.hostId)_\(tap.eventId)",
        title: rexProgram ?? (!routeTitle.isEmpty ? routeTitle : (tap.project ?? tap.statusTitle)),
        titleIsHost: route == nil,
        mux: route?.multiplexer ?? "shell",
        directory: tap.project,
        agent: tap.agent,
        state: state,
        stateSource: .hook,
        since: now,
        message: tap.questionText ?? tap.body,
        route: route,
        session: route?.session,
        window: (route == nil || (route?.window.isEmpty ?? true)) ? nil : route!.window,
        agentSession: route?.agentSession ?? tap.session
    )
}
