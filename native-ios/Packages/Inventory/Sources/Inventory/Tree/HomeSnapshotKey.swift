import ShinModels

/// The canonical Home snapshot key (#810).
///
/// A session that has a remote target is keyed by `target:<serverID>/<identity>`. Two computers can both run
/// `tmux:main`, and closing and reopening the same `hc` session hands out a fresh `OpenSession.id`, so the identity
/// (not the open-session UUID) is what a stored snapshot must survive. A bare shell has no target and falls back to
/// `tab:<sessionID>`.
public enum HomeSnapshotKey {
    public static let targetPrefix = "target:"
    public static let tabPrefix = "tab:"

    /// `target:<serverID>/<identity>` when the session has one, else `tab:<sessionID>`.
    public static func resolve(serverID: String, targetIdentity: String?, sessionID: String) -> String {
        let identity = targetIdentity?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !identity.isEmpty else { return "\(tabPrefix)\(sessionID)" }
        return "\(targetPrefix)\(serverID)/\(identity)"
    }

    /// Convenience for callers that already hold the target; identical to passing `target?.identity`.
    public static func resolve(serverID: String, target: RemoteSessionTarget?, sessionID: String) -> String {
        resolve(serverID: serverID, targetIdentity: target?.identity, sessionID: sessionID)
    }

    /// The key the pre-#810 cache used: an open-session UUID for `tab:` keys, otherwise the key itself. The app tries
    /// this only after the canonical key misses, so old snapshot files still resolve once (#810).
    public static func legacySessionID(from key: String) -> String {
        key.hasPrefix(tabPrefix) ? String(key.dropFirst(tabPrefix.count)) : key
    }
}
