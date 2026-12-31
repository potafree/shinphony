import AppCore
import Foundation
import HomeUI
import Inventory

/// #811: the canonical key an open session's Home snapshot lives under (`target:<serverID>/<identity>` when the
/// session attaches a remote target, else `tab:<sessionID>`). The app adapter writes with it; HomeUI reads cards
/// with the same key.
public enum HomeSnapshotWiring {
    public static func key(for session: OpenSession) -> String {
        HomeSnapshotKey.resolve(serverID: session.serverID, target: session.target, sessionID: session.id)
    }
}

/// R2a (#670 item 8): Home's snapshot cards read the R2c `SessionSnapshotStore`. #811 adds the canonical
/// `HomeSnapshotKey` and keeps a pre-#810 cache (stored under the open-session UUID) resolvable.
public final class HomeSessionSnapshots: HomeSnapshotProviding, @unchecked Sendable {
    public let store: SessionSnapshotStore
    private let lock = NSLock()
    /// Canonical key -> the open-session UUIDs it was handed. A pre-#810 file lives under the UUID.
    private var legacyIDs: [String: [String]] = [:]

    public init(store: SessionSnapshotStore) {
        self.store = store
    }

    /// Registers an open session's canonical key so an old file stored under its bare UUID still resolves.
    public func register(sessionID: String, key: String) {
        lock.lock()
        defer { lock.unlock() }
        var ids = legacyIDs[key] ?? []
        if !ids.contains(sessionID) { ids.append(sessionID) }
        legacyIDs[key] = ids
    }

    public func snapshot(for sessionId: String) async -> HomeSnapshot? {
        for key in storeKeys(for: sessionId) {
            if let stored = await store.load(sessionId: key) {
                return HomeSnapshot(data: stored.data, capturedAt: stored.capturedAt)
            }
        }
        return nil
    }

    /// The store keys to try for a Home card key, in order: the key itself, its legacy form (a `tab:` prefix
    /// stripped), the Home tree id and its legacy form, then any open-session UUID registered for the key.
    public func storeKeys(for requested: String) -> [String] {
        var keys: [String] = []
        func add(_ key: String) {
            guard !key.isEmpty, !keys.contains(key) else { return }
            keys.append(key)
        }
        add(requested)
        add(HomeSnapshotKey.legacySessionID(from: requested))
        let treeId = HomeTree.openSessionId(cardId: requested)
        add(treeId)
        add(HomeSnapshotKey.legacySessionID(from: treeId))
        lock.lock()
        let mapped = legacyIDs[requested] ?? []
        lock.unlock()
        for id in mapped { add(id) }
        return keys
    }
}

/// #811: a small `@MainActor` hot cache of the newest snapshots (12 by default). `AppCoordinator.render()` reads
/// `times` synchronously, so returning to Home draws real terminal cards on frame 0 with no disk round-trip.
@MainActor
public final class HomeSnapshotHotCache {
    public struct Entry: Equatable, Sendable {
        public let key: String
        public let sessionID: String
        public let data: Data
        public let capturedAt: Date
        /// When the card last showed a fresher in-memory frame than `data` (#979 PW-C2); `times` reads it.
        public internal(set) var shownAt: Date
    }

    public let limit: Int
    private var entries: [Entry] = []

    public init(limit: Int = 12) {
        self.limit = limit
    }

    public func store(_ data: Data, capturedAt: Date, key: String, sessionID: String) {
        let previous = entries.last { $0.key == key }
        guard previous.map({ $0.capturedAt <= capturedAt }) ?? true else { return }
        entries.removeAll { $0.key == key }
        entries.append(Entry(key: key, sessionID: sessionID, data: data, capturedAt: capturedAt,
                             shownAt: max(capturedAt, previous?.shownAt ?? capturedAt)))
        if entries.count > limit { entries.removeFirst(entries.count - limit) }
    }

    /// #979 PW-C2: the card showed a fresher in-memory frame that was not JPEG-encoded. The synchronous `times`
    /// map follows it, so a later render never shows the older time; the stored bytes keep their own time.
    public func touch(key: String, shownAt: Date) {
        guard let index = entries.lastIndex(where: { $0.key == key }), entries[index].shownAt < shownAt else { return }
        entries[index].shownAt = shownAt
    }

    public func entry(for key: String) -> Entry? {
        entries.last { $0.key == key || $0.sessionID == key }
    }

    /// The synchronous `HomeListInput.snapshotTimes` map: each card reads its canonical key or bare session id.
    public var times: [String: Date] {
        var out: [String: Date] = [:]
        for entry in entries {
            out[entry.key] = entry.shownAt
            out[entry.sessionID] = entry.shownAt
        }
        return out
    }

    public func remove(key: String, sessionID: String) {
        entries.removeAll { $0.key == key || $0.sessionID == sessionID }
    }

    public var count: Int { entries.count }
}
