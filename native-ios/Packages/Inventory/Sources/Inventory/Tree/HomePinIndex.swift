import Foundation
import ShinModels

/// One target the Home pin list can show, built from the unfiltered `ConversationTree` plus the stored records and
/// the confirmed host `hc` labels (Phase 2, #835). The item carries the representative conversation, its computer
/// and who owns the pin.
public struct HomePinIndexItem: Equatable, Sendable {
    public var key: HomeTargetKey
    public var source: HomePinSource
    /// Position in the person's list; records keep their stored rank, host-only pins follow by recency.
    public var rank: Int
    public var title: String
    public var serverId: String
    public var hostName: String
    public var isPinned: Bool
    /// A tmux row (session / window): the context menu says "Pin session to Home".
    public var isWindowRow: Bool
    public var availability: HomePinAvailability
    public var conversation: TreeConversation
    public var groupKind: TreeGroupKind

    public init(
        key: HomeTargetKey, source: HomePinSource, rank: Int, title: String, serverId: String, hostName: String,
        isPinned: Bool, isWindowRow: Bool, availability: HomePinAvailability, conversation: TreeConversation,
        groupKind: TreeGroupKind
    ) {
        self.key = key
        self.source = source
        self.rank = rank
        self.title = title
        self.serverId = serverId
        self.hostName = hostName
        self.isPinned = isPinned
        self.isWindowRow = isWindowRow
        self.availability = availability
        self.conversation = conversation
        self.groupKind = groupKind
    }

    public var state: HomePinState {
        HomePinState(key: key, source: source, isPinned: isPinned, availability: availability)
    }
}

/// A pure function over the unfiltered tree, the stored records and the confirmed host `hc` labels (architecture
/// doc §5, Inventory). It matches by exact `(serverID, identity)` — never by name — so two computers with identical
/// raw tmux / `hc` identities stay distinct, and a target whose instance was rebuilt does not inherit a bookmark.
public enum HomePinIndex {
    private struct Candidate {
        var conversation: TreeConversation
        var groupKind: TreeGroupKind
        var machine: TreeMachine
        var source: HomePinSource
        var isWindowRow: Bool
    }

    /// Every eligible target, pinned or not: the Home pin menu needs both. Records keep their stored rank; host-only
    /// pins follow in recency order; everything else sorts last.
    public static func eligible(
        tree: ConversationTree, records: [HomePinRecord] = [], hostLabels: [String: Set<String>]? = nil
    ) -> [HomePinIndexItem] {
        let recordByKey = Dictionary(records.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let labels = resolvedHostLabels(tree: tree, hostLabels: hostLabels)

        var candidates: [HomeTargetKey: Candidate] = [:]
        for machine in tree.machines {
            for group in machine.groups {
                for conversation in group.conversations where !conversation.isFinished {
                    let target = conversation.target
                    if group.kind == .pinned {
                        let identity = target?.identity ?? conversation.id
                        let key = HomeTargetKey(serverID: machine.serverId, identity: identity)
                        insert(
                            key: key, source: .hostHC, conversation: conversation, groupKind: group.kind,
                            machine: machine, isWindowRow: false, into: &candidates)
                        continue
                    }
                    guard let target, let source = target.homePinSource else { continue }
                    let key = HomeTargetKey(serverID: machine.serverId, identity: target.identity)
                    insert(
                        key: key, source: source, conversation: conversation, groupKind: group.kind,
                        machine: machine, isWindowRow: group.kind == .tmuxSession, into: &candidates)
                }
            }
        }

        // Host-only pins (no stored record) get a rank after every record, in recency order.
        var hostOnly: [HomeTargetKey] = []
        for (key, candidate) in candidates
        where recordByKey[key] == nil && candidate.source == .hostHC
            && labels[candidate.machine.serverId]?.contains(key.identity) == true {
            hostOnly.append(key)
        }
        hostOnly.sort { a, b in
            let at = candidates[a]?.conversation.updatedAt ?? Date(timeIntervalSince1970: 0)
            let bt = candidates[b]?.conversation.updatedAt ?? Date(timeIntervalSince1970: 0)
            if at != bt { return at > bt }
            if a.serverID != b.serverID { return a.serverID < b.serverID }
            return a.identity < b.identity
        }
        var hostRank: [HomeTargetKey: Int] = [:]
        for (index, key) in hostOnly.enumerated() { hostRank[key] = 1_000_000 + index }

        var items: [HomePinIndexItem] = []
        for (key, candidate) in candidates {
            let record = recordByKey[key]
            let labelsForServer = labels[candidate.machine.serverId]
            let hostPinned = labelsForServer?.contains(key.identity) == true
            // `hostHC` membership is host-authoritative: once a host read exists for the computer, a stale record
            // cannot keep a session pinned. With no read at all the record is the last confirmed state. A local
            // (tmux / Rex) pin is this device's own record.
            let isPinned: Bool
            switch candidate.source {
            case .hostHC:
                isPinned = labelsForServer != nil ? hostPinned : (record != nil)
            case .local:
                isPinned = record != nil
            }
            let source = record?.source ?? candidate.source
            let rank: Int
            if isPinned, let record {
                rank = record.rank
            } else if isPinned, candidate.source == .hostHC {
                rank = hostRank[key] ?? Int.max
            } else {
                rank = Int.max
            }
            // A live target's own title wins; the stored title is only a fallback when the live title is empty.
            let liveTitle = candidate.conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let title = liveTitle.isEmpty ? (record?.shortTitle ?? "") : candidate.conversation.title
            items.append(HomePinIndexItem(
                key: key, source: source, rank: rank, title: title, serverId: candidate.machine.serverId,
                hostName: candidate.machine.serverName, isPinned: isPinned, isWindowRow: candidate.isWindowRow,
                availability: .live, conversation: candidate.conversation, groupKind: candidate.groupKind))
        }
        items.sort(by: comesFirst)
        return items
    }

    /// The pinned projection in the person's order, derived from `eligible`.
    public static func build(
        tree: ConversationTree, records: [HomePinRecord] = [], hostLabels: [String: Set<String>]? = nil
    ) -> [HomePinIndexItem] {
        eligible(tree: tree, records: records, hostLabels: hostLabels).filter(\.isPinned)
    }

    /// A host's confirmed `hc` identities. When the caller does not supply them, the tree's own `.pinned` group is
    /// the host-authoritative signal (this keeps the pre-#835 `Pinned` section working unchanged).
    private static func resolvedHostLabels(
        tree: ConversationTree, hostLabels: [String: Set<String>]?
    ) -> [String: Set<String>] {
        if let hostLabels { return hostLabels }
        var labels: [String: Set<String>] = [:]
        for machine in tree.machines {
            for group in machine.groups where group.kind == .pinned {
                for conversation in group.conversations where !conversation.isFinished {
                    labels[machine.serverId, default: []].insert(conversation.target?.identity ?? conversation.id)
                }
            }
        }
        return labels
    }

    private static func insert(
        key: HomeTargetKey, source: HomePinSource, conversation: TreeConversation, groupKind: TreeGroupKind,
        machine: TreeMachine, isWindowRow: Bool, into candidates: inout [HomeTargetKey: Candidate]
    ) {
        let candidate = Candidate(
            conversation: conversation, groupKind: groupKind, machine: machine, source: source, isWindowRow: isWindowRow)
        guard let existing = candidates[key] else {
            candidates[key] = candidate
            return
        }
        // One tmux session with several windows is one pin: prefer the open / current window as the representative.
        if betterRepresentative(conversation, than: existing.conversation) {
            candidates[key] = candidate
        }
    }

    private static func betterRepresentative(_ a: TreeConversation, than b: TreeConversation) -> Bool {
        if a.isOpen != b.isOpen { return a.isOpen }
        if a.isCurrent != b.isCurrent { return a.isCurrent }
        let at = a.updatedAt ?? Date(timeIntervalSince1970: 0)
        let bt = b.updatedAt ?? Date(timeIntervalSince1970: 0)
        return at > bt
    }

    private static func comesFirst(_ a: HomePinIndexItem, _ b: HomePinIndexItem) -> Bool {
        if a.rank != b.rank { return a.rank < b.rank }
        if a.serverId != b.serverId { return a.serverId < b.serverId }
        return a.key.identity < b.key.identity
    }
}
