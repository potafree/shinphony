import Foundation
import ShinL10n
import ShinModels

/// The line a computer's session list shows when the tapped task's session is gone (Dart `taskSessionGone`,
/// lib/src/task_push_route.dart:10). ShinRouting's `taskSessionGone` is this text.
public var taskSessionGoneLine: String { L10n.Inventory.taskSessionGone }

/// Home after the pushes: the tree with each session's latest pushed state, and the rows that wait on the person.
public struct HomePushStatusResult: Sendable {
    public var tree: ConversationTree
    public var needsYou: [AgentEntry]

    public init(tree: ConversationTree, needsYou: [AgentEntry]) {
        self.tree = tree
        self.needsYou = needsYou
    }
}

/// NR-99c: merges what pushes told the app (the `AgentInventoryStore` view per host: Working, Done, Approval,
/// Failed, a question) into the Home tree, the native session list.
///
/// - A row the store has for a pane the tree lists (`matchesTarget`) sets that row's state and note line when it
///   is newer than the tree's own read of the pane (a fact with a time; a newer read wins). One row per session (B7).
/// - A row the tree cannot place (no route, or a pane not discovered yet: a Live Activity or an approval) still
///   shows, in the computer's "From notifications" group.
/// - Needs you is every store row that asks for the person; a later Done or idle from the same session that the app
///   was told about replaces it in the store, so it leaves Needs you too.
public enum HomePushStatus {
    public static let pushGroupId = "push"
    public static var pushGroupLabel: String { L10n.Inventory.fromNotifications }

    public static func apply(_ tree: ConversationTree, views: [String: AgentHostView]) -> HomePushStatusResult {
        var needsYou: [AgentEntry] = []
        let machines = tree.machines.map { machine -> TreeMachine in
            let rows = views[machine.serverId]?.conversations ?? []
            guard !rows.isEmpty else { return machine }
            for row in rows where row.needsYou {
                let allConversations = machine.conversations + machine.conversations.flatMap(\.helpers)
                let match = allConversations.first { conversation in
                    guard let target = conversation.target else { return false }
                    return row.matchesTarget(multiplexer: target.manager.rawValue, name: target.name, title: conversation.rawTitle)
                }
                needsYou.append(AgentEntry(conversation: row, hostId: machine.serverId, hostName: machine.serverName,
                                           projectedTitle: match?.title))
            }
            var placed: Set<String> = []
            func overlay(_ conversation: TreeConversation) -> TreeConversation {
                var out = conversation
                out.helpers = conversation.helpers.map(overlay)
                guard let target = conversation.target,
                      let row = rows.first(where: {
                          $0.matchesTarget(multiplexer: target.manager.rawValue, name: target.name, title: conversation.rawTitle)
                      })
                else { return out }
                placed.insert(row.id)
                let hasOnlyCreationTimestamp = target.manager == .hc
                    && target.hcCreatedMs != nil
                    && target.hcStatusMs == nil
                    && conversation.activity == nil
                let statusAt: Date? = hasOnlyCreationTimestamp ? nil : target.observedAt
                guard let activity = pushActivity(row.state), newer(row.since, than: statusAt) else { return out }
                out.activity = activity
                out.message = row.message
                out.updatedAt = row.since
                return out
            }
            var copy = machine
            copy.groups = machine.groups.map { group in
                var g = group
                g.conversations = group.conversations.map(overlay)
                return g
            }
            let unplaced = rows.filter { !placed.contains($0.id) && pushActivity($0.state) != nil }
            if !unplaced.isEmpty {
                let conversations = unplaced.map { row in
                    TreeConversation(
                        id: "\(pushGroupId):\(row.id)",
                        title: AgentEntry(conversation: row, hostId: machine.serverId, hostName: machine.serverName).title,
                        agent: row.agent, activity: pushActivity(row.state), message: row.message, updatedAt: row.since)
                }
                copy.groups.append(TreeGroup(
                    id: pushGroupId, label: pushGroupLabel, kind: .other, conversations: conversations))
            }
            return copy
        }
        return HomePushStatusResult(tree: ConversationTree(machines: machines), needsYou: needsYou)
    }

    /// The pushed row a Home push row (`push:<row id>`) stands for.
    public static func row(forTreeId id: String, in views: [String: AgentHostView]) -> (hostId: String, row: AgentConversation)? {
        let prefix = "\(pushGroupId):"
        guard id.hasPrefix(prefix) else { return nil }
        let rowId = String(id.dropFirst(prefix.count))
        for (hostId, view) in views {
            if let row = view.conversations.first(where: { $0.id == rowId }) { return (hostId, row) }
        }
        return nil
    }

    static func pushActivity(_ state: AgentState) -> String? {
        switch state {
        case .question: return "question"
        case .approval: return "approval"
        case .working: return "working"
        case .done: return "done"
        case .failed: return "failed"
        case .idle: return "idle"
        case .unknown: return nil
        }
    }

    private static func newer(_ candidate: Date?, than: Date?) -> Bool {
        guard let candidate else { return false }
        return than == nil || candidate > than!
    }
}
