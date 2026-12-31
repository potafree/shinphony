import AppCore
import Foundation
import HomeUI
import Sessions
import ShinModels
import TerminalScreen

/// The rail and full switcher share one working set. Local pin choices are scoped to
/// an open tab's identity and project onto a private copy of the cached tree.
@MainActor
public final class QuickSwitcherAppWiring {
    private var latch = SessionWorkingSetLatch()
    private struct LocalPin {
        let serverID: String
        let target: RemoteSessionTarget
        let pinned: Bool
        let generation: Int

        func matches(_ session: OpenSession) -> Bool {
            session.serverID == serverID && session.target?.sameIdentity(target) == true &&
                session.target?.hcCoreId == target.hcCoreId && session.bindingGeneration == generation
        }
    }
    private var pins: [String: LocalPin] = [:]

    public init() {}

    public static func previewEntry(for session: OpenSession, cache: HomeSnapshotHotCache) -> HomeSnapshotHotCache.Entry? {
        cache.entry(for: HomeSnapshotWiring.key(for: session))
    }

    public func togglePin(for session: OpenSession, treeStore: HerdrTreeStore) {
        guard let target = session.target, target.manager == .hc,
              !treeStore.ancestry(for: target, serverID: session.serverID).isEmpty else { return }
        let previous = pins[session.id].flatMap { $0.matches(session) ? $0.pinned : nil }
            ?? treeStore.snapshot(for: target, serverID: session.serverID)?.entries[target.name]?.target.hcPinned
            ?? target.hcPinned ?? false
        pins[session.id] = LocalPin(serverID: session.serverID, target: target, pinned: !previous, generation: session.bindingGeneration)
        latch.reclassify(sessionID: session.id)
    }

    public func project(sessions: [OpenSession], currentID: String?, previousID: String?,
                        treeStore: HerdrTreeStore, needsYouIDs: Set<String>,
                        serverIDs: Set<String>? = nil,
                        verifiedTargets: [String: [RemoteSessionTarget]] = [:],
                        additionalScopedUrgentIDs: Set<String> = [], hostTitles: [String: String] = [:]) -> QuickSwitcherRailProjection {
        pins = pins.filter { id, pin in sessions.contains { $0.id == id && pin.matches($0) } }
        let overrides = pins.mapValues(\.pinned)
        let liveness = serverIDs.map { servers in
            Dictionary(uniqueKeysWithValues: sessions.map { session in
                (session.id, QuickSwitcherLiveness.evaluate(session, serverIDs: servers, treeStore: treeStore,
                    verifiedTargets: verifiedTargets[session.serverID] ?? []))
            })
        }
        let eligible = liveness.map { Set($0.filter { $0.value.isEligible }.keys) }
        let ended = Set(liveness?.filter { $0.value == .confirmedEnded }.keys.map { $0 } ?? [])
        return QuickSwitcherRailProjection.build(openSessions: sessions, currentID: currentID, previousID: previousID,
                                                 treeStore: treeStore, latch: &latch, needsYouIDs: needsYouIDs,
                                                 eligibleIDs: eligible, pinOverrides: overrides, endedIDs: ended,
                                                 additionalScopedUrgentIDs: additionalScopedUrgentIDs,
                                                 displayTitles: Dictionary(uniqueKeysWithValues: sessions.map { ($0.id, SessionDisplayProjection.title(for: $0, treeStore: treeStore)) }),
                                                 hostTitles: hostTitles)
    }

    public static func canSelect(_ slot: QuickSwitcherRailProjection.PrimarySlot, sessions: [OpenSession],
                                 projection: QuickSwitcherRailProjection) -> Bool {
        sessions.contains { $0.id == slot.id && $0.bindingGeneration == slot.bindingGeneration && !$0.userDisconnected } &&
            projection.switchableSlots.contains { $0.id == slot.id && $0.bindingGeneration == slot.bindingGeneration }
    }

    /// Count of non-Current eligible Needs You items on the current host (both on-rail switchable primary tabs
    /// and off-rail verified helpers). Used by KeyBarSwitcherButton's static 6 pt amber dot.
    public static func switcherBadgeCount(
        projection: QuickSwitcherRailProjection,
        urgentIDs: Set<String>
    ) -> Int {
        let currentID = projection.current?.id
        let onRailUrgent = projection.switchableSlots.filter { $0.id != currentID && urgentIDs.contains($0.id) }.count
        return onRailUrgent + projection.urgentOffRailCount
    }

    public func switcherSession(for session: OpenSession, hostTitle: String, sessions: [OpenSession],
                                treeStore: HerdrTreeStore) -> SwitcherSession {
        let pin = pins[session.id].flatMap { $0.matches(session) ? $0.pinned : nil }
        let role = SessionHierarchyPolicy.role(for: session, treeStore: treeStore,
                                               promotedOpenSessionIDs: latch.promotedOpenSessionIDs, pinOverride: pin)
        var parentID: String?
        var ancestry: [String] = []
        if let target = session.target {
            ancestry = treeStore.ancestry(for: target, serverID: session.serverID).reversed().map {
                SessionDisplayProjection.label(for: .init(address: $0.address, name: $0.name), session: session,
                                               sessions: sessions, treeStore: treeStore)
            }
            if case let .transientLeafHelper(parent, _, _) = role {
                parentID = Self.openTab(address: parent, of: session, sessions: sessions, treeStore: treeStore)?.id
            }
        }
        let display = SessionDisplayProjection.title(for: session, treeStore: treeStore)
        return SwitcherSession(id: session.id, name: display.primary, hostName: hostTitle,
                               isConnected: session.isConnected, agent: session.target?.agent, serverID: session.serverID,
                               parentSessionID: parentID, ancestry: ancestry, address: session.target?.name)
    }

    public static func openTab(address: String, of session: OpenSession, sessions: [OpenSession],
                               treeStore: HerdrTreeStore) -> OpenSession? {
        guard let target = session.target else { return nil }
        let tree = treeStore.snapshot(for: target, serverID: session.serverID)
        return sessions.first { candidate in
            guard !candidate.isPlaceholder, candidate.serverID == session.serverID,
                  let other = candidate.target, other.manager == .hc, other.name == address,
                  (other.hcCoreId == target.hcCoreId || other.hcCoreId == nil || target.hcCoreId == nil),
                  other.hcSession == target.hcSession,
                  other.hcSocket == target.hcSocket else { return false }
            return tree?.entries[address].map { other.sameIdentity($0.target) } ?? true
        }
    }

    public static func lineage(for session: OpenSession, hostTitle: String, treeStore: HerdrTreeStore, sessions: [OpenSession] = []) -> HerdrLineage? {
        guard let target = session.target else { return nil }
        let ancestry = treeStore.ancestry(for: target, serverID: session.serverID)
        guard let parent = ancestry.first else { return nil }
        let root = ancestry.count > 1 ? ancestry.last : nil
        return HerdrLineage(parentTitle: SessionDisplayProjection.label(for: .init(address: parent.address, name: parent.name), session: session, sessions: sessions, treeStore: treeStore),
                            rootTitle: root.map { SessionDisplayProjection.label(for: .init(address: $0.address, name: $0.name), session: session, sessions: sessions, treeStore: treeStore) }, hostTitle: hostTitle)
    }

    public static func ownHelpers(for session: OpenSession, treeStore: HerdrTreeStore) -> HelperSubtreeSummary? {
        guard let target = session.target,
              !treeStore.ancestry(for: target, serverID: session.serverID).isEmpty else { return nil }
        let summary = treeStore.descendantSummary(for: target, serverID: session.serverID)
        return summary.count > 0 ? summary : nil
    }
}
