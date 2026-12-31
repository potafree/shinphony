import Foundation
import Inventory
import ShinConnect
import ShinKit
import ShinModels

public enum DiscoveryPushAuthorization: Equatable, Sendable {
    case authorized
    case provisional
    case unavailable
}

public struct DiscoveryPushState: Equatable, Sendable {
    public var registered: Bool
    public var authorization: DiscoveryPushAuthorization
    public var relayPairedHostIDs: Set<String>

    public init(
        registered: Bool = false,
        authorization: DiscoveryPushAuthorization = .unavailable,
        relayPairedHostIDs: Set<String> = []
    ) {
        self.registered = registered
        self.authorization = authorization
        self.relayPairedHostIDs = relayPairedHostIDs
    }

    public func isLivePushActive(for serverID: String) -> Bool {
        registered
            && (authorization == .authorized || authorization == .provisional)
            && relayPairedHostIDs.contains(serverID)
    }
}

public struct DiscoveryFeedPolicy: Equatable, Sendable {
    public var homeInterval: Duration
    public var needsYouInitialInterval: Duration
    public var needsYouBackedOffInterval: Duration
    public var needsYouBackoffThreshold: Int
    public var failureBackoff: Duration
    public var sleepToleranceFraction: Double

    public init(
        homeInterval: Duration = .seconds(5),
        needsYouInitialInterval: Duration = .seconds(30),
        needsYouBackedOffInterval: Duration = .seconds(120),
        needsYouBackoffThreshold: Int = 4,
        failureBackoff: Duration = .seconds(300),
        sleepToleranceFraction: Double = 0.1
    ) {
        self.homeInterval = homeInterval
        self.needsYouInitialInterval = needsYouInitialInterval
        self.needsYouBackedOffInterval = needsYouBackedOffInterval
        self.needsYouBackoffThreshold = max(1, needsYouBackoffThreshold)
        self.failureBackoff = failureBackoff
        self.sleepToleranceFraction = max(0, sleepToleranceFraction)
    }
}

public enum DiscoveryDemand: Equatable, Sendable {
    case none
    case home(Duration)
    case needsYou(Duration)
}

public struct DiscoveryReadResult: Equatable, Sendable {
    public var outcome: EntryReadOutcome
    public var discovery: TreeDiscovery?
    public var needsUser: Bool
    public var failure: ConnectFailure?
    public var refederated: [String: TreeDiscovery]?

    public init(
        outcome: EntryReadOutcome,
        discovery: TreeDiscovery? = nil,
        needsUser: Bool = false,
        failure: ConnectFailure? = nil,
        refederated: [String: TreeDiscovery]? = nil
    ) {
        self.outcome = outcome
        self.discovery = discovery
        self.needsUser = needsUser
        self.failure = failure
        self.refederated = refederated
    }
}

public struct DiscoveryFeedSnapshot: Equatable, Sendable {
    public var discovered: [String: TreeDiscovery]
    public var asksToConnect: Set<String>
    public var failures: [String: ConnectFailure]

    public init(
        discovered: [String: TreeDiscovery] = [:],
        asksToConnect: Set<String> = [],
        failures: [String: ConnectFailure] = [:]
    ) {
        self.discovered = discovered
        self.asksToConnect = asksToConnect
        self.failures = failures
    }
}

public actor DiscoveryFeed {
    public typealias ReadHost = @Sendable (ServerProfile) async -> DiscoveryReadResult
    public typealias WouldPrompt = @Sendable (ServerProfile) async -> Bool
    public typealias Sleep = @Sendable (_ duration: Duration, _ tolerance: Duration) async throws -> Void
    public typealias OnIdle = @Sendable (Set<String>) async -> Void

    private struct ComputerState {
        var lastReadAt: Duration?
        var lastFailed = false
        var unchangedNeedsYouReads = 0
        var needsYouArmedAt: Duration?
        var lastDiscovery: TreeDiscovery?
    }

    private let readHost: ReadHost
    private let wouldPrompt: WouldPrompt
    private let clock: any AppClock
    private let policy: DiscoveryFeedPolicy
    private let sleepClosure: Sleep?
    private let onIdle: OnIdle?

    private var servers: [ServerProfile] = []
    private var activeServerID: String?
    private var homeVisible = false
    private var homeEnteredAt: Duration?
    private var lifecycleActive = false
    private var needsYouActive = false
    private var pushState = DiscoveryPushState()
    private var needsUserIDs: Set<String> = []
    private var externalAsksToConnect: Set<String> = []

    private var states: [String: ComputerState] = [:]
    private var demandedIDs: Set<String> = []
    private var started = false
    private var inFlightBatch = false
    private var driverTask: Task<Void, Never>?
    private var driverGeneration = 0

    public private(set) var snapshot = DiscoveryFeedSnapshot()
    private var lastPublishedSnapshot = DiscoveryFeedSnapshot()
    public private(set) var batchWakeups = 0

    private var listeners: [Int: AsyncStream<DiscoveryFeedSnapshot>.Continuation] = [:]
    private var nextListenerID = 0
    private var batchWaiters: [(target: Int, continuation: CheckedContinuation<Void, Never>)] = []

    public init(
        read: @escaping ReadHost,
        wouldPrompt: @escaping WouldPrompt = { entryReadMetadataWouldPrompt($0) },
        clock: any AppClock,
        policy: DiscoveryFeedPolicy = DiscoveryFeedPolicy(),
        sleep: Sleep? = nil,
        onIdle: OnIdle? = nil
    ) {
        self.readHost = read
        self.wouldPrompt = wouldPrompt
        self.clock = clock
        self.policy = policy
        self.sleepClosure = sleep
        self.onIdle = onIdle
    }

    public func updates() -> AsyncStream<DiscoveryFeedSnapshot> {
        let (stream, continuation) = AsyncStream.makeStream(of: DiscoveryFeedSnapshot.self)
        nextListenerID += 1
        let id = nextListenerID
        listeners[id] = continuation
        continuation.yield(snapshot)
        continuation.onTermination = { [weak self] _ in
            guard let self else { return }
            Task { await self.removeListener(id) }
        }
        return stream
    }

    private func removeListener(_ id: Int) {
        listeners[id] = nil
    }

    public func start() {
        guard !started else { return }
        started = true
        if homeVisible, homeEnteredAt == nil { homeEnteredAt = clock.uptime }
        syncDemandChanges()
        reschedule()
    }

    public func stop() {
        started = false
        cancelDriver()
        let dropped = demandedIDs
        demandedIDs = []
        if !dropped.isEmpty, let onIdle {
            Task { await onIdle(dropped) }
        }
    }

    public func setServers(_ newServers: [ServerProfile]) {
        servers = newServers
        let ids = Set(newServers.map(\.id))
        let removed = Set(states.keys).subtracting(ids)
        states = states.filter { ids.contains($0.key) }
        needsUserIDs = needsUserIDs.filter { ids.contains($0) }
        externalAsksToConnect = externalAsksToConnect.filter { ids.contains($0) }
        snapshot.discovered = snapshot.discovered.filter { ids.contains($0.key) }
        snapshot.failures = snapshot.failures.filter { ids.contains($0.key) }
        recomputeAsksToConnect()
        publishIfChanged()
        if !removed.isEmpty, let onIdle {
            Task { await onIdle(removed) }
        }
        syncDemandChanges()
        reschedule()
    }

    public func setActiveServer(_ serverID: String?) {
        activeServerID = serverID
    }

    public func setHomeVisible(_ visible: Bool) {
        guard homeVisible != visible else { return }
        homeVisible = visible
        let now = clock.uptime
        if visible {
            homeEnteredAt = now
            for id in states.keys {
                states[id]?.unchangedNeedsYouReads = 0
                states[id]?.needsYouArmedAt = nil
            }
        } else {
            for server in servers {
                var state = states[server.id] ?? ComputerState()
                state.needsYouArmedAt = now
                states[server.id] = state
            }
        }
        syncDemandChanges()
        reschedule()
    }

    public func setLifecycleActive(_ active: Bool) {
        guard lifecycleActive != active else { return }
        lifecycleActive = active
        if active, homeVisible {
            homeEnteredAt = clock.uptime
        }
        syncDemandChanges()
        reschedule()
    }

    public func setNeedsYouActive(_ active: Bool) {
        guard needsYouActive != active else { return }
        needsYouActive = active
        if active {
            let now = clock.uptime
            for server in servers {
                var state = states[server.id] ?? ComputerState()
                if state.needsYouArmedAt == nil { state.needsYouArmedAt = now }
                states[server.id] = state
            }
        }
        syncDemandChanges()
        reschedule()
    }

    public func setPushState(_ state: DiscoveryPushState) {
        guard pushState != state else { return }
        pushState = state
        let now = clock.uptime
        for server in servers where !state.isLivePushActive(for: server.id) {
            var current = states[server.id] ?? ComputerState()
            if current.needsYouArmedAt == nil { current.needsYouArmedAt = now }
            states[server.id] = current
        }
        syncDemandChanges()
        reschedule()
    }

    public func setAsksToConnect(_ ids: Set<String>) {
        externalAsksToConnect = ids
        recomputeAsksToConnect()
        publishIfChanged()
        syncDemandChanges()
        reschedule()
    }

    public func returnedToForeground() {
        let now = clock.uptime
        for id in states.keys {
            states[id]?.unchangedNeedsYouReads = 0
        }
        if homeVisible {
            homeEnteredAt = now
        }
        syncDemandChanges()
        reschedule()
    }

    public func userAction() {
        for id in states.keys {
            states[id]?.unchangedNeedsYouReads = 0
        }
        reschedule()
    }

    public func pushReceived(for serverID: String) {
        states[serverID]?.unchangedNeedsYouReads = 0
        reschedule()
    }

    public func recordExternalSnapshot(_ external: DiscoveryFeedSnapshot, readServerIDs: Set<String> = []) {
        let now = clock.uptime
        snapshot = external
        for id in readServerIDs {
            var state = states[id] ?? ComputerState()
            state.lastReadAt = now
            state.lastFailed = external.failures[id] != nil || external.discovered[id]?.failure != nil
            state.lastDiscovery = external.discovered[id]
            state.unchangedNeedsYouReads = 0
            states[id] = state
            if !external.asksToConnect.contains(id) {
                needsUserIDs.remove(id)
                externalAsksToConnect.remove(id)
            }
        }
        recomputeAsksToConnect()
        publishIfChanged()
        syncDemandChanges()
        reschedule()
    }

    public func refreshNow() async {
        let eligible = await filterPromptFree(servers)
        guard !eligible.isEmpty else {
            recomputeAsksToConnect()
            publishIfChanged()
            return
        }
        await executeBatch(eligible, forceResetFailure: true)
        reschedule()
    }

    public func demand(for server: ServerProfile) -> DiscoveryDemand {
        guard lifecycleActive else { return .none }
        if entryReadMetadataWouldPrompt(server) { return .none }
        if needsUserIDs.contains(server.id) || externalAsksToConnect.contains(server.id) { return .none }
        if homeVisible {
            return .home(policy.homeInterval)
        }
        if needsYouActive {
            if pushState.isLivePushActive(for: server.id) { return .none }
            let unchanged = states[server.id]?.unchangedNeedsYouReads ?? 0
            let interval = unchanged >= policy.needsYouBackoffThreshold
                ? policy.needsYouBackedOffInterval
                : policy.needsYouInitialInterval
            return .needsYou(interval)
        }
        return .none
    }

    public func waitUntilBatchCount(_ count: Int) async {
        if batchWakeups >= count { return }
        await withCheckedContinuation { continuation in
            if batchWakeups >= count {
                continuation.resume()
            } else {
                batchWaiters.append((count, continuation))
            }
        }
    }

    private func filterPromptFree(_ list: [ServerProfile]) async -> [ServerProfile] {
        var result: [ServerProfile] = []
        for server in list {
            if entryReadMetadataWouldPrompt(server) { continue }
            if await wouldPrompt(server) { continue }
            result.append(server)
        }
        return result
    }

    private func syncDemandChanges() {
        let currentDemanded = Set(servers.filter { demand(for: $0) != .none }.map(\.id))
        let newlyIdle = demandedIDs.subtracting(currentDemanded)
        demandedIDs = currentDemanded
        if !newlyIdle.isEmpty, let onIdle {
            Task { await onIdle(newlyIdle) }
        }
    }

    private func nextDue(for server: ServerProfile, at now: Duration) -> Duration? {
        let activeDemand = demand(for: server)
        guard activeDemand != .none else { return nil }
        let state = states[server.id] ?? ComputerState()
        if state.lastFailed, let last = state.lastReadAt {
            return last + policy.failureBackoff
        }
        switch activeDemand {
        case .none:
            return nil
        case let .home(interval):
            guard let last = state.lastReadAt else { return now }
            if let entered = homeEnteredAt, entered > last { return now }
            return last + interval
        case let .needsYou(interval):
            let baseline = state.lastReadAt ?? state.needsYouArmedAt ?? now
            return baseline + interval
        }
    }

    private func reschedule() {
        guard started, !inFlightBatch else { return }
        let now = clock.uptime
        var earliest: Duration?
        for server in servers {
            guard let due = nextDue(for: server, at: now) else { continue }
            if let current = earliest {
                if due < current { earliest = due }
            } else {
                earliest = due
            }
        }
        guard let earliest else {
            cancelDriver()
            return
        }
        let delay = max(.zero, earliest - now)
        cancelDriver()
        driverGeneration += 1
        let generation = driverGeneration
        let tolerance = delay * policy.sleepToleranceFraction
        driverTask = Task { [weak self] in
            if delay > .zero {
                do {
                    try await self?.performSleep(duration: delay, tolerance: tolerance)
                } catch {
                    return
                }
            }
            guard !Task.isCancelled else { return }
            await self?.runDueBatch(generation: generation)
        }
    }

    private func performSleep(duration: Duration, tolerance: Duration) async throws {
        if let sleepClosure {
            try await sleepClosure(duration, tolerance)
        } else {
            try await clock.sleep(for: duration)
        }
    }

    private func cancelDriver() {
        driverGeneration += 1
        driverTask?.cancel()
        driverTask = nil
    }

    private func runDueBatch(generation: Int) async {
        guard started, generation == driverGeneration else { return }
        driverTask = nil
        let now = clock.uptime
        let due = servers.filter { server in
            guard let dueAt = nextDue(for: server, at: now) else { return false }
            return dueAt <= now
        }
        guard !due.isEmpty else {
            reschedule()
            return
        }
        let eligible = await filterPromptFree(due)
        guard !eligible.isEmpty else {
            reschedule()
            return
        }
        await executeBatch(eligible, forceResetFailure: false)
        reschedule()
    }

    private func executeBatch(_ batch: [ServerProfile], forceResetFailure: Bool) async {
        inFlightBatch = true
        let readHost = readHost
        let results: [(ServerProfile, DiscoveryReadResult)] = await withTaskGroup(
            of: (ServerProfile, DiscoveryReadResult).self
        ) { group in
            for server in batch {
                group.addTask {
                    let result = await readHost(server)
                    return (server, result)
                }
            }
            var collected: [(ServerProfile, DiscoveryReadResult)] = []
            for await pair in group { collected.append(pair) }
            return collected
        }

        let finishedAt = clock.uptime
        let validIDs = Set(servers.map(\.id))
        let isNeedsYouMode = !homeVisible && needsYouActive
        for (server, result) in results {
            guard validIDs.contains(server.id) else { continue }
            var state = states[server.id] ?? ComputerState()
            state.lastReadAt = finishedAt
            if result.needsUser {
                needsUserIDs.insert(server.id)
                snapshot.failures[server.id] = nil
                state.lastFailed = false
            } else if result.outcome == .failed {
                needsUserIDs.remove(server.id)
                state.lastFailed = true
                if let discovery = result.discovery {
                    snapshot.discovered[server.id] = discovery
                }
                snapshot.failures[server.id] = result.failure
            } else {
                needsUserIDs.remove(server.id)
                externalAsksToConnect.remove(server.id)
                state.lastFailed = false
                snapshot.failures[server.id] = nil
                let previous = state.lastDiscovery ?? TreeDiscovery()
                let next = result.discovery ?? TreeDiscovery()
                if isNeedsYouMode {
                    if next == previous {
                        state.unchangedNeedsYouReads += 1
                    } else {
                        state.unchangedNeedsYouReads = 0
                    }
                } else if forceResetFailure {
                    state.unchangedNeedsYouReads = 0
                }
                state.lastDiscovery = next
                if let discovery = result.discovery {
                    snapshot.discovered[server.id] = discovery
                }
            }
            if let refederated = result.refederated {
                for (id, value) in refederated where validIDs.contains(id) {
                    snapshot.discovered[id] = value
                }
            }
            states[server.id] = state
        }

        recomputeAsksToConnect()
        inFlightBatch = false
        batchWakeups += 1
        publishIfChanged()
        syncDemandChanges()
        resumeBatchWaiters()
    }

    private func recomputeAsksToConnect() {
        var asks = needsUserIDs.union(externalAsksToConnect)
        for server in servers where entryReadMetadataWouldPrompt(server) && snapshot.discovered[server.id] == nil {
            asks.insert(server.id)
        }
        snapshot.asksToConnect = asks
    }

    private func publishIfChanged() {
        guard snapshot != lastPublishedSnapshot else { return }
        lastPublishedSnapshot = snapshot
        for continuation in listeners.values {
            continuation.yield(snapshot)
        }
    }

    private func resumeBatchWaiters() {
        let ready = batchWaiters.filter { batchWakeups >= $0.target }
        batchWaiters.removeAll { batchWakeups >= $0.target }
        for waiter in ready {
            waiter.continuation.resume()
        }
    }
}
