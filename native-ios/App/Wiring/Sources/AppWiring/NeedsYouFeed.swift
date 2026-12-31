import Foundation
import Inventory

/// The "Needs you" capsule's entries from the home tree. hc rows waiting on the person (`blocked`) are the
/// questions; each keeps the time it started waiting, because discovery stamps every read with the read time and
/// the watcher plays a (session, since) pair once.
public struct NeedsYouFeed: Sendable {
    private var blockedSince: [String: Date] = [:]

    public init() {}

    public mutating func entries(from tree: ConversationTree, now: Date) -> [AgentEntry] {
        var entries: [AgentEntry] = []
        var still: [String: Date] = [:]
        for machine in tree.machines {
            for conversation in machine.groups.flatMap(\.conversations) + machine.groups.flatMap(\.conversations).flatMap(\.helpers)
            where conversation.target?.manager == .hc && conversation.activity == "blocked" {
                let since = blockedSince[conversation.id] ?? now
                still[conversation.id] = since
                entries.append(AgentEntry(
                    conversation: AgentConversation(
                        id: conversation.id, title: conversation.rawTitle, mux: "hc",
                        group: conversation.target?.hcSpace.map { AgentGroup(name: $0, kind: "hcSpace") },
                        directory: conversation.target?.directory, agent: conversation.agent,
                        state: .question, stateSource: .mux, since: since, message: conversation.message),
                    hostId: machine.server.id, hostName: machine.server.name, projectedTitle: conversation.title))
            }
        }
        blockedSince = still
        return entries
    }
}
