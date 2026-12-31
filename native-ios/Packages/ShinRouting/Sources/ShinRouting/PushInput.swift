import Foundation
import Inventory

public extension AgentPushInput {
    /// A push the app saw (shown, tapped, or the Live Activity's tap) as the Agents store takes it (NR-99c). The app
    /// and the replay harness share this mapping, so a replayed push is recorded exactly as a real one.
    /// - `route`: the route the tap carried, or the one its plan opened (a sealed route), or nil.
    init(tap: PushTap, route: AgentRouteContext?, body: String? = nil, question: String? = nil) {
        self.init(
            hostId: tap.hostId, eventId: tap.eventId, status: tap.status, project: tap.project,
            questionText: question, agent: tap.agent, context: route, category: tap.category,
            session: tap.session ?? route?.agentSession, at: tap.at, body: body)
    }
}

/// The pane an Agents row names for its agent session (D12). Port of Dart `AgentConversation.pane`
/// (lib/src/agent_inventory.dart:304): hc by window (else session), Rex by window, tmux by session.
public func tapPane(of row: AgentConversation) -> TapPane? {
    let name: String?
    switch row.mux {
    case "hc": name = row.window ?? row.session
    case "rex": name = row.window
    case "tmux": name = row.session
    default: return nil
    }
    guard let name, !name.isEmpty else { return nil }
    return TapPane(mux: row.mux, name: name)
}
