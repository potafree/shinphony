import Foundation
import ShinConnect

/// Which saved computer a pooled transport belongs to (#732). Since PW-D2 the pool names shared transports by typed
/// role, so a key is read back with `EnsureRole(poolKey:)`; an open tab's session connection is a registry session,
/// not named here. Home shows a computer connected while the pool reports it live, or resuming within its bound.
public enum LiveConnections {
    public static func serverID(forEnsureID id: String) -> String? {
        EnsureRole(poolKey: id).serverID
    }

    public static func serverIDs(in ids: Set<String>) -> Set<String> {
        Set(ids.compactMap(serverID(forEnsureID:)))
    }

    /// The computers Home shows connected: a shared transport is open, or was closed on purpose within the
    /// resuming bound (D7, the pool drops expired ones). A failed dial is not connected.
    public static func serverIDs(in reachability: [String: ServerReachability]) -> Set<String> {
        Set(reachability.compactMap { id, state in
            switch state {
            case .live, .resuming: id
            case .down: nil
            }
        })
    }
}
