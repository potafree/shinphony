import Foundation
import Sessions
import ShinModels

public struct HelperSubtreeSummary: Equatable, Sendable {
    public var count: Int
    public var blocked: Int
    public var working: Int
    public var attention: Int

    public init(count: Int = 0, blocked: Int = 0, working: Int = 0, attention: Int = 0) {
        self.count = count
        self.blocked = blocked
        self.working = working
        self.attention = attention
    }
}

public enum SessionHierarchyRole: Equatable, Sendable {
    case nonHcWorkspace
    case rootCoordinator(descendants: HelperSubtreeSummary)
    case intermediateCoordinator(parentAddress: String, rootAddress: String, descendants: HelperSubtreeSummary)
    case pinnedHelper(parentAddress: String, rootAddress: String)
    case transientLeafHelper(parentAddress: String, rootAddress: String, depth: Int)

    public var isPrimaryWorkspace: Bool {
        if case .transientLeafHelper = self { return false }
        return true
    }
}

public struct SessionWorkingSetLatch: Equatable, Sendable {
    public private(set) var promotedOpenSessionIDs: Set<String> = []
    private struct Identity: Equatable, Sendable {
        let serverID: String
        let target: RemoteSessionTarget?
        let generation: Int
    }
    private var identities: [String: Identity] = [:]
    private var insertionOrder: [String] = []

    public init() {}

    public mutating func reclassify(sessionID: String) {
        promotedOpenSessionIDs.remove(sessionID)
        identities[sessionID] = nil
    }

    fileprivate mutating func reconcile(_ sessions: [OpenSession]) {
        let current = Dictionary(sessions.map { ($0.id, Identity(serverID: $0.serverID, target: $0.target, generation: $0.bindingGeneration)) },
                                 uniquingKeysWith: { first, _ in first })
        promotedOpenSessionIDs = promotedOpenSessionIDs.filter { id in
            guard let before = identities[id], let after = current[id], before.serverID == after.serverID, before.generation == after.generation else { return false }
            guard let a = before.target, let b = after.target else { return before.target == after.target }
            return a.sameIdentity(b) && (a.hcCoreId == nil || b.hcCoreId == nil || a.hcCoreId == b.hcCoreId)
        }
        identities = current
        insertionOrder.removeAll { current[$0] == nil }
        let retained = Set(insertionOrder)
        insertionOrder += sessions.map(\.id).filter { !retained.contains($0) }
    }

    fileprivate func orderedSessions(_ sessions: [OpenSession]) -> [OpenSession] {
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return insertionOrder.compactMap { byID[$0] }
    }

    fileprivate mutating func promote(_ id: String) {
        promotedOpenSessionIDs.insert(id)
    }
}

public enum SessionHierarchyPolicy {
    public static func role(for session: OpenSession, treeStore: HerdrTreeStore,
                            promotedOpenSessionIDs: Set<String> = [], pinOverride: Bool? = nil) -> SessionHierarchyRole {
        guard let target = session.target, target.manager == .hc else { return .nonHcWorkspace }
        let snapshot = treeStore.snapshot(for: target, serverID: session.serverID)
        let summary = snapshot?.descendantSummary(for: target) ?? HelperSubtreeSummary()
        guard let snapshot, snapshot.matchesIncarnation(of: target), let parent = snapshot.parent(of: target), parent != target.name else {
            return .rootCoordinator(descendants: summary)
        }
        let ancestry = snapshot.ancestry(for: target)
        // An absent/dead parent, cycle, or chain exceeding the supported depth keeps the tab reachable.
        guard let root = ancestry.last, root.parent == nil else { return .rootCoordinator(descendants: summary) }
        if pinOverride ?? snapshot.entry(for: target)?.target.hcPinned ?? target.hcPinned ?? false {
            return .pinnedHelper(parentAddress: parent, rootAddress: root.address)
        }
        if summary.count > 0 || summary.attention > 0 || promotedOpenSessionIDs.contains(session.id) {
            return .intermediateCoordinator(parentAddress: parent, rootAddress: root.address, descendants: summary)
        }
        return .transientLeafHelper(parentAddress: parent, rootAddress: root.address, depth: ancestry.count)
    }
}

public struct QuickSwitcherRailProjection: Equatable, Sendable {
    public struct PrimarySlot: Equatable, Sendable, Identifiable {
        public let sessionID: String
        public let title: String
        public var displayMetadata: [String]
        public let role: SessionHierarchyRole
        public let isCurrent: Bool
        public let isPrevious: Bool
        public let bindingGeneration: Int
        public let status: SessionStatus
        public let failure: SessionFailure?
        public var id: String { sessionID }
    }

    public struct LeafContext: Equatable, Sendable {
        public let leafSessionID: String
        public let leafTitle: String
        public let parentAddress: String
        public let parentSessionID: String?
        public let parentTitle: String
        public let rootAddress: String
    }

    public let primarySlots: [PrimarySlot]
    public let current: PrimarySlot?
    public var switchableSlots: [PrimarySlot] { primarySlots.filter { !$0.isCurrent } }
    public let currentLeafContext: LeafContext?
    public let urgentOffRailCount: Int
    public let urgentTargets: [String]
    public let confirmedEndedBindings: [String: Int]

    public static func build(
        openSessions: [OpenSession], currentID: String?, previousID: String?, treeStore: HerdrTreeStore,
        latch: inout SessionWorkingSetLatch, needsYouIDs: Set<String>,
        eligibleIDs: Set<String>? = nil, pinOverrides: [String: Bool] = [:],
        endedIDs: Set<String> = [], additionalScopedUrgentIDs: Set<String> = [],
        displayTitles: [String: SessionDisplayTitle] = [:], hostTitles: [String: String] = [:]
    ) -> Self {
        latch.reconcile(openSessions)
        var pinned: [PrimarySlot] = []
        var primary: [PrimarySlot] = []
        var leafContext: LeafContext?
        var current: PrimarySlot?
        func title(_ session: OpenSession) -> SessionDisplayTitle {
            displayTitles[session.id] ?? SessionDisplayTitle.resolve(openTitle: session.title,
                hasCustomTitle: session.hasCustomTitle, target: session.target)
        }
        let eligible = eligibleIDs ?? Set(openSessions.map(\.id))
        for session in latch.orderedSessions(openSessions) {
            let isCurrent = session.id == currentID
            // Retain all identities in the latch, but a dead child cannot enter the
            // fallback that promotes an orphan to a workspace.
            guard eligible.contains(session.id) || isCurrent else { continue }
            let role = SessionHierarchyPolicy.role(for: session, treeStore: treeStore,
                                                   promotedOpenSessionIDs: latch.promotedOpenSessionIDs,
                                                   pinOverride: pinOverrides[session.id])
            if eligible.contains(session.id), case .intermediateCoordinator = role { latch.promote(session.id) }
            let slot = PrimarySlot(sessionID: session.id, title: title(session).primary, displayMetadata: title(session).metadata, role: role,
                                   isCurrent: isCurrent, isPrevious: session.id == previousID,
                                   bindingGeneration: session.bindingGeneration, status: session.status,
                                   failure: endedIDs.contains(session.id) || session.remoteEndConfirmed || session.target?.isHcFinished == true
                                       ? .targetGone : session.failure)
            if isCurrent { current = slot }
            if role.isPrimaryWorkspace, eligible.contains(session.id) {
                let isPinned = pinOverrides[session.id] ?? session.target.map { target in
                    treeStore.snapshot(for: target, serverID: session.serverID)?.entry(for: target)?.target.hcPinned
                        ?? target.hcPinned ?? false
                } ?? false
                if isPinned { pinned.append(slot) } else { primary.append(slot) }
            } else if session.id == currentID, let target = session.target,
                      case let .transientLeafHelper(parent, root, _) = role {
                let parentRow = treeStore.ancestry(for: target, serverID: session.serverID).first
                let parentTab = openSessions.first {
                    guard let candidate = $0.target else { return false }
                    return $0.serverID == session.serverID && candidate.manager == .hc &&
                        candidate.hcSession == target.hcSession && candidate.hcSocket == target.hcSocket &&
                        (candidate.hcCoreId == target.hcCoreId || candidate.hcCoreId == nil || target.hcCoreId == nil) &&
                        candidate.name == parent &&
                        treeStore.snapshot(for: candidate, serverID: session.serverID)?.matchesIncarnation(of: candidate) != false
                }
                leafContext = LeafContext(leafSessionID: session.id, leafTitle: title(session).primary, parentAddress: parent,
                                          parentSessionID: parentTab?.id, parentTitle: parentTab.map { title($0).primary } ??
                                            treeStore.snapshot(for: target, serverID: session.serverID)?.entries[parent].map { SessionDisplayTitle.resolve(target: $0.target).primary } ?? parentRow?.name ?? parent,
                                          rootAddress: root)
            }
        }
        let rawSlots = pinned + primary
        let visible = Set(rawSlots.map(\.id) + [current?.id].compactMap { $0 })
        let display = SessionDisplayTitle.disambiguate(openSessions.filter { visible.contains($0.id) }.map {
            SessionDisplayTitle.Sibling(id: $0.id, title: title($0), host: hostTitles[$0.serverID] ?? $0.serverID,
                                        address: $0.target?.name ?? "")
        })
        func decorated(_ slot: PrimarySlot) -> PrimarySlot {
            var copy = slot
            copy.displayMetadata = display[slot.id]?.metadata ?? slot.displayMetadata
            return copy
        }
        let slots = rawSlots.map(decorated)
        current = current.map(decorated)
        let primaryIDs = Set(slots.map(\.sessionID))
        let currentServer = openSessions.first { $0.id == currentID }?.serverID
        let scoped = Set(openSessions.filter { eligible.contains($0.id) &&
            (currentServer == nil || $0.serverID == currentServer) && $0.id != currentID }.map(\.id))
        let urgent = needsYouIDs.intersection(scoped).subtracting(primaryIDs).union(additionalScopedUrgentIDs).sorted()
        return Self(primarySlots: slots, current: current, currentLeafContext: leafContext, urgentOffRailCount: urgent.count,
                    urgentTargets: urgent, confirmedEndedBindings: Dictionary(uniqueKeysWithValues:
                        openSessions.filter { endedIDs.contains($0.id) }.map { ($0.id, $0.bindingGeneration) }))
    }
}
