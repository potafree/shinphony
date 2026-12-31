import Foundation
import ShinModels

public struct TreeSeatedEntry: Sendable {
    public var conversation: AgentConversation
    public var hostId: String
    public var hostName: String
    public var tree: TreeConversation?
    public var helpers: [TreeSeatedEntry]
    public var asOf: Date?

    public init(
        conversation: AgentConversation, hostId: String, hostName: String,
        tree: TreeConversation? = nil, helpers: [TreeSeatedEntry] = [], asOf: Date? = nil
    ) {
        self.conversation = conversation
        self.hostId = hostId
        self.hostName = hostName
        self.tree = tree
        self.helpers = helpers
        self.asOf = asOf
    }

    public var id: String { conversation.id }

    public func seated(with tree: TreeConversation) -> TreeSeatedEntry {
        TreeSeatedEntry(
            conversation: conversation, hostId: hostId, hostName: hostName,
            tree: tree, helpers: helpers, asOf: asOf)
    }
}

private func coarseSeatedEntry(
    machine: TreeMachine, conversation: TreeConversation, helpers: [TreeConversation]
) -> TreeSeatedEntry {
    let working = conversation.activity == "working"
    let groupName = conversation.target?.hcSpace
    let entry = AgentConversation(
        id: conversation.id, title: conversation.title,
        mux: conversation.target?.manager.rawValue ?? "shell",
        group: groupName.map { AgentGroup(name: $0, kind: "hcSpace") },
        directory: conversation.target?.directory,
        agent: conversation.agent,
        state: working ? .working : .idle, stateSource: .mux,
        since: conversation.updatedAt, message: conversation.message)
    return TreeSeatedEntry(
        conversation: entry, hostId: machine.serverId, hostName: machine.serverName,
        tree: conversation,
        helpers: helpers.map {
            coarseSeatedEntry(machine: machine, conversation: $0, helpers: [])
        })
}

public func buildTreeSeatedEntries(
    machines: [TreeMachine], store: AgentInventoryStore, now: Date? = nil
) -> [TreeSeatedEntry] {
    var entries: [TreeSeatedEntry] = []
    for machine in machines {
        let hostId = machine.serverId
        let view = store.viewFor(hostId, now: now)
        let rows = view.conversations
        let hasInventory = !rows.isEmpty
        var known: [TreeSeatedEntry] = rows.map {
            TreeSeatedEntry(
                conversation: $0, hostId: hostId, hostName: machine.serverName,
                asOf: view.asOfFor($0.id))
        }
        var unmatched: [TreeConversation] = []
        for conversation in machine.conversations {
            if conversation.isHelper { continue }
            guard conversation.target != nil else { continue }
            if !hasInventory {
                known.append(coarseSeatedEntry(
                    machine: machine, conversation: conversation, helpers: conversation.helpers))
                continue
            }
            var seated = false
            for index in known.indices where known[index].tree == nil {
                let entry = known[index]
                if entry.conversation.matchesTarget(
                    multiplexer: conversation.target?.manager.rawValue,
                    name: conversation.target?.name, title: conversation.rawTitle) {
                    known[index] = entry.seated(with: conversation)
                    seated = true
                    break
                }
            }
            if !seated {
                unmatched.append(conversation)
            }
        }
        for conversation in unmatched {
            known.append(TreeSeatedEntry(
                conversation: AgentConversation(
                    id: conversation.id, title: conversation.title,
                    mux: conversation.target?.manager.rawValue ?? "shell",
                    directory: conversation.target?.directory,
                    agent: conversation.agent,
                    state: .unknown, stateSource: .none, since: conversation.updatedAt),
                hostId: hostId, hostName: machine.serverName, tree: conversation))
        }
        entries.append(contentsOf: known)
    }
    return entries
}
