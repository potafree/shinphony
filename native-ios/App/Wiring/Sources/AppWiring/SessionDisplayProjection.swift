import AppCore
import Inventory
import ShinModels
import TerminalScreen

/// Shared, scope-aware presentation for the open tab ledger. Neither the registry nor its routing targets
/// are rewritten by this projection.
public enum SessionDisplayProjection {
    public static func title(for session: OpenSession, liveTarget: RemoteSessionTarget? = nil) -> SessionDisplayTitle {
        SessionDisplayTitle.resolve(openTitle: session.title, hasCustomTitle: session.hasCustomTitle,
                                    target: session.target, liveTarget: liveTarget)
    }

    public static func liveTarget(for session: OpenSession, treeStore: HerdrTreeStore) -> RemoteSessionTarget? {
        guard let target = session.target, target.hasHcIdentity,
              let record = treeStore.livenessSnapshot(for: target, serverID: session.serverID),
              !record.snapshot.isStale, record.source != .pushHint,
              record.scope.coreID == target.hcCoreId,
              let live = record.snapshot.entries[target.name]?.target,
              SessionDisplayTitle.sameVerifiedHCBinding(target, live) else { return nil }
        return live
    }

    public static func title(for session: OpenSession, treeStore: HerdrTreeStore) -> SessionDisplayTitle {
        title(for: session, liveTarget: liveTarget(for: session, treeStore: treeStore))
    }

    public static func conversation(for session: OpenSession, tree: ConversationTree) -> TreeConversation? {
        if let target = session.target,
           let scoped = tree.location(of: target.identity, serverId: session.serverID)?.conversation {
            return scoped
        }
        return tree.location(of: "tab:" + session.id, serverId: session.serverID)?.conversation
    }

    public static func header(for session: OpenSession, host: String, treeStore: HerdrTreeStore) -> TerminalPageHeader {
        let live = liveTarget(for: session, treeStore: treeStore)
        let title = title(for: session, liveTarget: live)
        return TerminalPageHeader(title: title.primary, space: (live ?? session.target)?.hcSpace,
                                  computer: host, harness: title.harness)
    }

    @MainActor public static func label(for row: HcRowLabel, session: OpenSession, sessions: [OpenSession],
                             treeStore: HerdrTreeStore) -> String {
        if let tab = QuickSwitcherAppWiring.openTab(address: row.address, of: session, sessions: sessions, treeStore: treeStore) {
            return title(for: tab, treeStore: treeStore).primary
        }
        if let target = session.target,
           let entry = treeStore.snapshot(for: target, serverID: session.serverID)?.entries[row.address], entry.target.hasHcIdentity {
            return SessionDisplayTitle.resolve(target: entry.target).primary
        }
        return row.name ?? row.address
    }

    public struct HcRowLabel {
        public let address: String
        public let name: String?
        public init(address: String, name: String?) { self.address = address; self.name = name }
    }
}
