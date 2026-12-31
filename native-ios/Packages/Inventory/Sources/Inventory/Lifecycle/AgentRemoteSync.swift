import Foundation

public struct RelayHostPair: Equatable, Sendable {
    public var hostId: String
    public var name: String

    public init(hostId: String, name: String) {
        self.hostId = hostId
        self.name = name
    }
}

public final class AgentRemoteSync: @unchecked Sendable {
    public typealias HostRefs = @Sendable () async throws -> [String: RelayHostPair]?
    public typealias Opener = @Sendable (_ hostRef: String, _ envelope: RelaySealedEnvelope) async throws -> Data?
    public typealias Sleep = @Sendable (_ interval: TimeInterval) async throws -> Void

    public let client: InventoryRelayClient
    public let store: AgentInventoryStore
    public let interval: TimeInterval

    private let hostRefs: HostRefs
    private let open: Opener
    private let sleep: Sleep

    private let lock = NSLock()
    private var skippedUnknownHostsStorage = 0
    private var skippedEnvelopesStorage = 0
    private var decodeErrorsStorage = 0
    private var pollingTask: Task<Void, Never>?
    private struct Flight { var token: UUID; var task: Task<Void, Never> }
    private var inFlight: Flight?

    public init(
        client: InventoryRelayClient,
        store: AgentInventoryStore,
        hostRefs: @escaping HostRefs,
        open: @escaping Opener,
        interval: TimeInterval = 30,
        sleep: Sleep? = nil
    ) {
        self.client = client
        self.store = store
        self.hostRefs = hostRefs
        self.open = open
        self.interval = interval
        self.sleep = sleep ?? { interval in
            try await Task.sleep(nanoseconds: UInt64(max(0, interval) * 1_000_000_000))
        }
    }

    public var skippedUnknownHosts: Int {
        lock.lock(); defer { lock.unlock() }
        return skippedUnknownHostsStorage
    }

    public var skippedEnvelopes: Int {
        lock.lock(); defer { lock.unlock() }
        return skippedEnvelopesStorage
    }

    public var decodeErrors: Int {
        lock.lock(); defer { lock.unlock() }
        return decodeErrorsStorage
    }

    public var polling: Bool {
        lock.lock(); defer { lock.unlock() }
        return pollingTask != nil
    }

    public func start() {
        lock.lock()
        guard pollingTask == nil else {
            lock.unlock()
            return
        }
        let task = Task { [weak self] in
            await self?.refresh()
            while !Task.isCancelled {
                guard let self else { break }
                do {
                    try await sleep(interval)
                } catch {
                    if Task.isCancelled { break }
                    continue
                }
                if Task.isCancelled { break }
                await refresh()
            }
        }
        pollingTask = task
        lock.unlock()
    }

    public func stop() {
        lock.lock()
        let task = pollingTask
        pollingTask = nil
        lock.unlock()
        task?.cancel()
    }

    public func refresh() async {
        let claim = claimFlight()
        await claim.task.value
        if claim.isNew { finishFlight(claim.token) }
    }

    private func claimFlight() -> (token: UUID, task: Task<Void, Never>, isNew: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let existing = inFlight {
            return (existing.token, existing.task, false)
        }
        let token = UUID()
        let task = Task { [weak self] in
            if let self { await pass() }
        }
        inFlight = Flight(token: token, task: task)
        return (token, task, true)
    }

    private func finishFlight(_ token: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if inFlight?.token == token { inFlight = nil }
    }

    private func bumpUnknown() {
        lock.lock(); defer { lock.unlock() }
        skippedUnknownHostsStorage += 1
    }

    private func bumpEnvelope() {
        lock.lock(); defer { lock.unlock() }
        skippedEnvelopesStorage += 1
    }

    private func bumpDecode() {
        lock.lock(); defer { lock.unlock() }
        decodeErrorsStorage += 1
    }

    private func pass() async {
        let hosts: [String: RelayHostPair]?
        do {
            hosts = try await hostRefs()
        } catch {
            return
        }
        guard let hosts else { return }
        store.setPrivateHosts(Set(hosts.values.map(\.hostId)))
        if hosts.isEmpty {
            store.clearRemote()
            return
        }
        let entries: [RelayInventoryEntry]
        do {
            entries = try await client.fetch()
        } catch let error as InventoryRelayError {
            if error.code == "http_401" { store.clearRemote() }
            return
        } catch {
            return
        }
        for entry in entries {
            guard let hostId = hosts[entry.hostRef]?.hostId else {
                bumpUnknown()
                continue
            }
            let opened: Data?
            do {
                opened = try await open(entry.hostRef, entry.envelope)
            } catch {
                opened = nil
            }
            guard let opened else {
                bumpEnvelope()
                continue
            }
            guard let inventory = AgentInventory.parse(opened, hostId: hostId) else {
                bumpDecode()
                continue
            }
            store.setRemote(hostId, inventory, receivedAt: entry.receivedAt)
        }
    }
}
