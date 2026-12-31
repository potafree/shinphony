import Foundation
import ShinModels
import ShinStore

/// The relay's `POST /v1/hosts/revoke`. ShinNotify's `TaskNotificationClient.revoke(_:)` has this shape; the app
/// (NR-98) declares the conformance, so ShinPairing does not depend on ShinNotify.
public protocol RelayHostRevoking: Sendable {
    func revoke(_ hostId: String) async throws
}

/// This phone's record of a computer's notification Hook (`notification.daemon.<host>`).
public protocol NotificationHostRecords: Sendable {
    /// Every host id with a record, including deleted servers.
    func storedHosts() async -> [String]
    /// True when this phone believes the host still has a live relay pairing.
    func isConfigured(_ hostId: String) async -> Bool
    func remove(_ hostId: String) async
}

/// Hosts whose relay pairing still needs revoking (`notification.revoke.pending`).
public protocol PendingRelayRevokeStore: Sendable {
    func read() async -> [String]
    func add(_ hostId: String) async
    func remove(_ hostId: String) async
}

enum RelayHostID {
    static func isValid(_ value: String) -> Bool {
        value.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil
    }
}

/// `notification.daemon.<host>` in the Flutter shape: `{"binary","profile","platform","revoked"?}`.
public actor DefaultsNotificationHostRecords: NotificationHostRecords {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func storedHosts() async -> [String] {
        await store.read(DefaultsKeys.notificationDaemon).keys.filter { !$0.isEmpty }.sorted()
    }

    public func isConfigured(_ hostId: String) async -> Bool {
        guard case let .ok(value) = await store.read(DefaultsKeys.notificationDaemon.key(hostId)),
              let object = value.objectValue
        else { return false }
        return object["revoked"] != .string("true")
    }

    public func remove(_ hostId: String) async {
        try? await store.remove(DefaultsKeys.notificationDaemon.key(hostId), receipt: receipt)
    }
}

/// `notification.revoke.pending`: a JSON array of host ids, removed when empty. An optional queue: a store failure
/// never blocks a delete.
public actor DefaultsPendingRelayRevokes: PendingRelayRevokeStore {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func read() async -> [String] {
        guard case let .ok(value) = await store.read(DefaultsKeys.notificationRevokePending),
              case let .array(items) = value
        else { return [] }
        return items.compactMap { item in
            if case let .string(host) = item, RelayHostID.isValid(host) { return host }
            return nil
        }
    }

    public func add(_ hostId: String) async {
        guard RelayHostID.isValid(hostId) else { return }
        let hosts = await read()
        guard !hosts.contains(hostId) else { return }
        await save(hosts + [hostId])
    }

    public func remove(_ hostId: String) async {
        let hosts = await read()
        guard hosts.contains(hostId) else { return }
        await save(hosts.filter { $0 != hostId })
    }

    private func save(_ hosts: [String]) async {
        if hosts.isEmpty {
            try? await store.remove(DefaultsKeys.notificationRevokePending, receipt: receipt)
        } else {
            try? await store.write(.array(hosts.map(JSONValue.string)), to: DefaultsKeys.notificationRevokePending,
                                   receipt: receipt)
        }
    }
}

/// Revokes the relay pairing of a deleted or unknown computer once, removes its local record first, and queues a
/// failed revoke for the next pass (app start, return to the foreground). Passes never overlap. `savedServers` is
/// nil until the saved connections have loaded: before that every record would look like an orphan.
public actor RelayRevocationQueue {
    public enum DropOutcome: Equatable, Sendable {
        /// Not revoked: the servers have not loaded, or the host is a saved server.
        case held
        case revoked
        /// Queued for the next pass.
        case failed
    }

    private let relay: any RelayHostRevoking
    private let records: any NotificationHostRecords
    private let pending: any PendingRelayRevokeStore
    private var deleted: [String] = []
    private var dropping: Set<String> = []
    private var pass: Task<Void, Never>?
    /// Trace codes in order (`push.host_unknown`, `revoke.held`, `revoke.sent`, `revoke.failed`); never a host id.
    public private(set) var events: [String] = []

    public init(relay: any RelayHostRevoking, records: any NotificationHostRecords, pending: any PendingRelayRevokeStore) {
        self.relay = relay
        self.records = records
        self.pending = pending
    }

    /// A server was deleted: the next pass forgets its record and revokes it if it was paired.
    public func serverDeleted(_ hostId: String) {
        if !deleted.contains(hostId) { deleted.append(hostId) }
    }

    /// A push named a host this phone does not know. Queued first, so a lost answer or a closed app retries.
    public func dropUnknownHost(_ hostId: String, savedServers: [String]?) async -> DropOutcome {
        events.append("push.host_unknown")
        guard let savedServers, !savedServers.isEmpty, !savedServers.contains(hostId), !dropping.contains(hostId) else {
            events.append("revoke.held")
            return .held
        }
        dropping.insert(hostId)
        defer { dropping.remove(hostId) }
        await pending.add(hostId)
        do {
            try await relay.revoke(hostId)
            await pending.remove(hostId)
            events.append("revoke.sent")
            return .revoked
        } catch {
            events.append("revoke.failed")
            return .failed
        }
    }

    /// One shared pass: deleted servers, orphan records, then the queue. A second call joins the running pass.
    public func retryPending(savedServers: [String]?) async {
        if let pass {
            await pass.value
            return
        }
        let task = Task { await self.runPass(savedServers: savedServers) }
        pass = task
        await task.value
        pass = nil
    }

    private func runPass(savedServers: [String]?) async {
        guard let savedServers else { return }
        for host in deleted {
            let configured = await records.isConfigured(host)
            await records.remove(host)
            if configured { await revokeOrQueue(host) }
            deleted.removeAll { $0 == host }
        }
        if !savedServers.isEmpty {
            for host in await records.storedHosts() where !savedServers.contains(host) {
                await records.remove(host)
                await pending.add(host)
            }
        }
        for host in await pending.read() {
            if savedServers.contains(host) {
                await pending.remove(host)
                continue
            }
            if (try? await relay.revoke(host)) != nil { await pending.remove(host) }
        }
    }

    private func revokeOrQueue(_ host: String) async {
        do {
            try await relay.revoke(host)
            await pending.remove(host)
        } catch {
            await pending.add(host)
        }
    }
}
