import AppCore
import Inventory
import ShinModels

/// The home tree: every saved server, its open sessions from the registry and what the last discovery found.
public enum HomeTree {
    /// `live` is the set of computer ids the connection pool holds an open session for (#732): the header is
    /// connected while the pool holds it, not from a discovery result that can go stale after the session closes.
    public static func build(
        servers: [ServerProfile], snapshot: RegistrySnapshot, discovered: [String: TreeDiscovery],
        live: Set<String> = [], treeStore: HerdrTreeStore = .shared,
        customTitles: [String: [String: String]] = [:]
    ) -> ConversationTree {
        ConversationTree.build(servers.map { server in
            let sessions = snapshot.sessions.filter { $0.serverID == server.id && !$0.isPlaceholder }
            let found = discovered[server.id]
            return MachineTreeInput(
                server: server,
                connected: live.contains(server.id) || sessions.contains(where: \.isConnected),
                open: sessions.map {
                    OpenConversation(
                        id: $0.id, title: $0.title, target: $0.target, updatedAt: $0.lastOpenedAt,
                        isConnecting: $0.status == .connecting || $0.status == .reconnecting,
                        hasCustomTitle: $0.hasCustomTitle, livePresentationTarget: SessionDisplayProjection.liveTarget(for: $0, treeStore: treeStore),
                        acceptsDiscoveryName: $0.target.flatMap { treeStore.livenessSnapshot(for: $0, serverID: server.id) } == nil)
                },
                discovered: found?.targets ?? [],
                tmuxWindows: found?.tmuxWindows ?? [],
                error: found?.failure)
        }, customTitles: customTitles)
    }

    /// R2a (#670): Continue Working candidates: the registry's open sessions (no placeholders) under their Home tree
    /// ids, so a card routes like a row and finds its conversation. `needsYouIds` are tree ids.
    public static func recentCandidates(
        snapshot: RegistrySnapshot, tree: ConversationTree, needsYouIds: Set<String>
    ) -> [RecentCandidate] {
        snapshot.sessions.filter { !$0.isPlaceholder && $0.showOnHome }.map { session in
            // A target session's Home tree id is its target identity, not `tab:<uuid>`; the target lookup keeps
            // `Continue Working` able to find the conversation (and its canonical snapshot key).
            let treeId = session.target.map { $0.identity }
                ?? tree.location(of: "tab:\(session.id)")?.conversation.id ?? "tab:\(session.id)"
            return RecentCandidate(
                id: treeId, serverId: session.serverID, focusedAt: session.lastOpenedAt,
                needsYou: needsYouIds.contains(treeId), connected: session.isConnected)
        }
    }

    /// The registry session id behind a Home card id (snapshots are stored per open session).
    public static func openSessionId(cardId: String) -> String {
        cardId.hasPrefix("tab:") ? String(cardId.dropFirst(4)) : cardId
    }
}
