import Foundation
import Inventory
import ShinModels
import ShinStore

/// Serial local storage of the ordered Home pin list (Phase 2, #835). One actor owns read/modify/write, so two
/// writers never interleave. It preserves the person's order, appends a new pin to the end, removes only the exact
/// target on unpin, and cleans one computer's pins **only** on an explicit delete — never on a transient offline or
/// partial read. It wraps `HomePinStore` (ShinStore) so the app has one dependency.
public actor PinnedTargetStore {
    private let store: HomePinStore

    public init(store: HomePinStore) {
        self.store = store
    }

    public func read() async -> HomePinRead { await store.read() }

    public func records() async -> [HomePinRecord] { await store.read().records }

    public func isPinned(_ key: HomeTargetKey) async -> Bool {
        await store.read().records.contains { $0.key == key }
    }

    @discardableResult
    public func set(
        _ key: HomeTargetKey, desired: Bool, source: HomePinSource, shortTitle: String, now: Date?
    ) async throws -> [HomePinRecord] {
        try await store.set(key, desired: desired, source: source, shortTitle: shortTitle, now: now)
    }

    /// A user-confirmed computer delete. The only path that removes a computer's pins.
    @discardableResult
    public func deleteServer(_ serverID: String) async throws -> [HomePinRecord] {
        try await store.deleteServer(serverID)
    }

    /// The host's confirmed `hc` membership: removes only `.hostHC` records no longer listed. Local tmux / Rex
    /// records are never touched here.
    @discardableResult
    public func reconcileHostPins(serverID: String, pinnedIdentities: Set<String>) async throws -> [HomePinRecord] {
        try await store.reconcileHostPins(serverID: serverID, pinnedIdentities: pinnedIdentities)
    }
}

/// How one discovery provider stood at a read (architecture doc §5, failure paths). A failed or not-probed provider
/// is never treated as an empty list, so a partial read cannot delete pins.
public enum ProviderReadStatus: String, Equatable, Sendable {
    case succeeded
    case failed
    case notProbed
}

/// Dispatches a Home pin by backend (Phase 2, #835): `hc` writes the host through `HomeHerdrActions.setPinned`
/// (in-flight dedupe, stale-response discard), while tmux and Rex are local bookmarks with zero remote writes.
public actor HomePinService {
    public typealias RemoteWriter = @Sendable (HomeTargetKey, Bool) async throws -> Void

    public enum Outcome: Equatable, Sendable {
        case applied
        case failed
        /// A write for the same target was already in flight.
        case skipped
    }

    private let local: PinnedTargetStore
    private let remoteWriter: RemoteWriter?
    private var inFlight: Set<HomeTargetKey> = []
    /// When the last local/remote write for a target began: a host read older than this is a stale tab and is discarded.
    private var lastWriteAt: [HomeTargetKey: Date] = [:]

    public init(local: PinnedTargetStore, remoteWriter: RemoteWriter? = nil) {
        self.local = local
        self.remoteWriter = remoteWriter
    }

    /// Pins or unpins one target. `hc` goes to the host; tmux / Rex write only this device.
    @discardableResult
    public func set(
        _ key: HomeTargetKey, source: HomePinSource, desired: Bool, shortTitle: String, now: Date = Date(),
        writer: RemoteWriter? = nil
    ) async -> Outcome {
        switch source {
        case .local:
            do {
                try await local.set(key, desired: desired, source: .local, shortTitle: shortTitle, now: now)
                lastWriteAt[key] = now
                return .applied
            } catch {
                return .failed
            }
        case .hostHC:
            // A per-call writer lets the app route production hc writes through the same dedupe / stale guard.
            guard let effectiveWriter = writer ?? remoteWriter else { return .failed }
            guard !inFlight.contains(key) else { return .skipped }
            inFlight.insert(key)
            lastWriteAt[key] = now
            do {
                try await effectiveWriter(key, desired)
                inFlight.remove(key)
                // Keep the ordered record in step with the host, so the row and its badge update at once.
                try? await local.set(key, desired: desired, source: .hostHC, shortTitle: shortTitle, now: now)
                return .applied
            } catch {
                inFlight.remove(key)
                return .failed
            }
        }
    }

    /// Applies the host's confirmed `hc` membership for one computer. A `nil` set means the read did not confirm the
    /// membership (failed / not probed), so every record is kept. A read older than the last write for a target is a
    /// stale tab and is discarded, so a slow reply cannot revive a pin the person just removed.
    public func applyHostRead(
        serverID: String, pinnedIdentities: Set<String>?, observedAt: Date, titles: [String: String] = [:]
    ) async {
        guard let pinnedIdentities else { return }
        let records = await local.records()
        for record in records where record.source == .hostHC && record.key.serverID == serverID {
            if let writeAt = lastWriteAt[record.key], observedAt < writeAt { continue }
            if !pinnedIdentities.contains(record.key.identity) {
                try? await local.set(
                    record.key, desired: false, source: .hostHC, shortTitle: record.shortTitle, now: observedAt)
            }
        }
        for identity in pinnedIdentities {
            let key = HomeTargetKey(serverID: serverID, identity: identity)
            if let writeAt = lastWriteAt[key], observedAt < writeAt { continue }
            if !records.contains(where: { $0.key == key }) {
                // A human title, never the raw identity.
                try? await local.set(
                    key, desired: true, source: .hostHC, shortTitle: titles[identity] ?? "", now: observedAt)
            }
        }
    }

    public func records() async -> [HomePinRecord] { await local.records() }

    public func isPinned(_ key: HomeTargetKey) async -> Bool { await local.isPinned(key) }

    /// The only path that removes a computer's pins.
    public func deleteServer(_ serverID: String) async {
        try? await local.deleteServer(serverID)
    }
}
