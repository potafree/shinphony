import AppCore
import Foundation
import Inventory
import ShinConnect
import ShinKit
import ShinModels
import ShinNotify
import ShinStore

/// One pooled connection that reads a computer's sessions (tmux, zellij, screen, byobu, hc).
public protocol DiscoverySession: Sendable {
    func poll() async throws -> TreeDiscovery
    func close() async
}

/// The tree's 5 s reads share one SSH connection per computer (NR-36): a connected tab lends its connection first
/// (the sideband); otherwise the pool opens one, silently (a discovery never prompts), and keeps it while the tree is
/// visible. Released computers close after `idleTimeout`; a poll inside that window keeps the connection.
public actor DiscoveryPool {
    public typealias Open = @Sendable (ServerProfile, ConnectIntent) async throws -> any DiscoverySession
    public typealias Sideband = @Sendable () async throws -> TreeDiscovery

    private let open: Open
    private let idleTimeout: Duration
    private let clock: (any AppClock)?
    private var sessions: [String: any DiscoverySession] = [:]
    private var closing: [String: Task<Void, Never>] = [:]

    public init(open: @escaping Open, idleTimeout: Duration = .seconds(30), clock: (any AppClock)? = nil) {
        self.open = open
        self.idleTimeout = idleTimeout
        self.clock = clock
    }

    public func poll(_ server: ServerProfile, sideband: Sideband? = nil) async throws -> TreeDiscovery {
        if let sideband, let lent = try? await sideband() { return lent }
        closing.removeValue(forKey: server.id)?.cancel()
        let session: any DiscoverySession
        if let pooled = sessions[server.id] {
            session = pooled
        } else {
            session = try await open(server, .silent)
            if let raced = sessions[server.id] {
                await session.close()
                return try await poll(raced, serverID: server.id)
            }
            sessions[server.id] = session
        }
        return try await poll(session, serverID: server.id)
    }

    private func poll(_ session: any DiscoverySession, serverID: String) async throws -> TreeDiscovery {
        do {
            return try await session.poll()
        } catch {
            if let current = sessions[serverID], current as AnyObject === session as AnyObject {
                sessions[serverID] = nil
            }
            await session.close()
            throw error
        }
    }

    /// The tree no longer shows this computer: close after the grace window.
    public func release(_ serverID: String) async {
        guard sessions[serverID] != nil else { return }
        closing.removeValue(forKey: serverID)?.cancel()
        if idleTimeout <= .zero {
            await drop(serverID)
            return
        }
        let timeout = idleTimeout
        let clock = clock
        closing[serverID] = Task { [weak self] in
            if let clock {
                try? await clock.sleep(for: timeout)
            } else {
                try? await Task.sleep(for: timeout, tolerance: timeout / 10)
            }
            guard !Task.isCancelled else { return }
            await self?.expire(serverID)
        }
    }

    private func expire(_ serverID: String) async {
        guard closing[serverID] != nil else { return }
        closing[serverID] = nil
        await drop(serverID)
    }

    private func drop(_ serverID: String) async {
        guard let session = sessions.removeValue(forKey: serverID) else { return }
        await session.close()
    }

    public func isOpen(_ serverID: String) -> Bool { sessions[serverID] != nil }

    public func closeAll() async {
        for task in closing.values { task.cancel() }
        closing = [:]
        let all = sessions
        sessions = [:]
        for session in all.values { await session.close() }
    }
}

/// The 5 s tree poll's inputs and reads. PW-D2: the poll and the entry read share the computer's `.service`
/// transport through leases; the tree holds one while it shows the computer.
public enum TreePolling {
    public static func ensureID(serverID: String) -> String { HomeDiscoveryRead.ensureID(serverID: serverID) }

    /// One spec per computer: polls every 5 s for computers with a connected tab OR prompt-free credentials (#784).
    public static func specs(
        servers: [ServerProfile], snapshot: RegistrySnapshot, asksToConnect: Set<String> = []
    ) -> [TreeMachineSpec] {
        servers.map { server in
            let hasConnectedTab = snapshot.sessions.contains { session in
                session.serverID == server.id && session.status == .connected
            }
            let canPollSilently = !entryReadMetadataWouldPrompt(server) && !asksToConnect.contains(server.id)
            return TreeMachineSpec(server: server, connected: hasConnectedTab || canPollSilently)
        }
    }

    public static func discover(
        _ spec: TreeMachineSpec, pool: DiscoveryPool, sideband: DiscoveryPool.Sideband? = nil
    ) async -> TreeDiscovery {
        guard spec.connected else { return TreeDiscovery() }
        do {
            return try await pool.poll(spec.server, sideband: sideband)
        } catch {
            return TreeDiscovery(failure: HomeDiscoveryRead.unreadable)
        }
    }
}

/// The production pooled session: a lease on the computer's `.service` transport, read with the home collector.
public final class EnsuredDiscoverySession: DiscoverySession {
    private let lease: ServiceLease

    init(lease: ServiceLease) {
        self.lease = lease
    }

    public static func opener(
        ensurer: any ConnectionEnsurer, pins: @escaping HomeDiscoveryRead.Pins
    ) -> DiscoveryPool.Open {
        { server, intent in
            let plan = try ConnectionPlan(profile: server)
            let target = EnsureTarget(
                role: HomeDiscoveryRead.role(serverID: server.id), plan: plan, attach: nil, hostPins: await pins(server.id))
            // A poll (M3): no pre-probe on reuse; a failed read drops the transport and the next poll redials.
            guard let lease = await ensurer.lease(target, intent: intent, entry: .poll).lease
            else { throw DiscoveryUnavailable() }
            return EnsuredDiscoverySession(lease: lease)
        }
    }

    public func poll() async throws -> TreeDiscovery {
        let result = await HomeDiscoveryRead.collect(on: lease.connection)
        return TreeDiscovery(targets: result.sessions)
    }

    public func close() async {
        // A pooled close is not a user Disconnect (#826): it returns the lease; the pool closes the transport after
        // its idle time when nothing else holds it.
        await lease.release()
    }
}

public struct DiscoveryUnavailable: Error, Sendable {}

/// The app's 5 s tree poll (NR-97/NR-36): owns the Inventory poller (not Sendable) and the pool, so the main-actor
/// coordinator only sends value snapshots across.
public actor TreePollLoop {
    private let pool: DiscoveryPool
    /// Only this actor touches the poller; its own gate keeps overlapping rounds out (`inFlight`).
    private final class Box: @unchecked Sendable {
        let poller: ConversationTreePoller
        init(_ poller: ConversationTreePoller) { self.poller = poller }
    }

    private let box: Box
    private var poller: ConversationTreePoller { box.poller }
    private var shown = false
    private var polled: Set<String> = []

    public init(pool: DiscoveryPool) {
        self.pool = pool
        box = Box(ConversationTreePoller(discoverer: { spec in await TreePolling.discover(spec, pool: pool) }))
    }

    /// One round: the active computer first, one computer per round. Returns the reads of connected computers.
    public func tick(
        servers: [ServerProfile], snapshot: RegistrySnapshot, asksToConnect: Set<String> = []
    ) async -> [String: TreeDiscovery] {
        let specs = TreePolling.specs(servers: servers, snapshot: snapshot, asksToConnect: asksToConnect)
        let active = snapshot.sessions.first { $0.id == snapshot.activeID }?.serverID
        let box = box
        await box.poller.updateMachines(specs, activeServerId: active)
        if shown {
            await box.poller.refresh(force: true)
        } else {
            shown = true
            await box.poller.show()
        }
        var found: [String: TreeDiscovery] = [:]
        for spec in specs where spec.connected {
            if let read = poller.snapshot(for: spec.serverId) {
                found[spec.serverId] = read
                polled.insert(spec.serverId)
            }
        }
        for gone in polled.subtracting(specs.filter(\.connected).map(\.serverId)) {
            polled.remove(gone)
            await pool.release(gone)
        }
        return found
    }

    /// The home tree left the screen: stop polling; pooled connections close after the idle window.
    public func hide() async {
        guard shown else { return }
        shown = false
        poller.hide()
        for id in polled { await pool.release(id) }
        polled = []
    }
}

public actor TabSidebandBook {
    public final class Loan: @unchecked Sendable {
        public let connection: any ChainConnection
        private let lock = NSLock()
        private var released = false
        private let onRelease: @Sendable () async -> Void

        init(connection: any ChainConnection, onRelease: @escaping @Sendable () async -> Void) {
            self.connection = connection
            self.onRelease = onRelease
        }

        public func release() async {
            let first = lock.withLock { () -> Bool in
                defer { released = true }
                return !released
            }
            if first { await onRelease() }
        }
    }

    private struct TabEntry {
        let serverID: String
        let connection: any ChainConnection
        var activeChannels: Int = 0
    }

    private let channelBudget: Int
    private var entries: [String: TabEntry] = [:]

    public init(channelBudget: Int = 4) {
        self.channelBudget = max(1, channelBudget)
    }

    public func register(sessionID: String, serverID: String, connection: any ChainConnection) {
        entries[sessionID] = TabEntry(serverID: serverID, connection: connection, activeChannels: 0)
    }

    public func retain(connectedSessionIDs: Set<String>) {
        entries = entries.filter { connectedSessionIDs.contains($0.key) }
    }

    public func remove(sessionID: String) {
        entries.removeValue(forKey: sessionID)
    }

    public func borrow(serverID: String) -> Loan? {
        guard let (sessionID, entry) = entries.first(where: {
            $0.value.serverID == serverID && $0.value.activeChannels < channelBudget
        }) else {
            return nil
        }
        entries[sessionID]?.activeChannels += 1
        return Loan(connection: entry.connection) { [weak self] in
            await self?.releaseChannel(sessionID: sessionID)
        }
    }

    public func activeChannels(for serverID: String) -> Int {
        entries.values.filter { $0.serverID == serverID }.reduce(0) { $0 + $1.activeChannels }
    }

    private func releaseChannel(sessionID: String) {
        guard var entry = entries[sessionID] else { return }
        entry.activeChannels = max(0, entry.activeChannels - 1)
        entries[sessionID] = entry
    }
}

public enum DiscoveryPushReadiness {
    public static func state(
        status: PushStatus,
        deviceConfigured: Bool,
        servers: [ServerProfile],
        defaults: DefaultsStore
    ) async -> DiscoveryPushState {
        let auth: DiscoveryPushAuthorization
        switch status.authorization {
        case .authorized: auth = .authorized
        case .provisional: auth = .provisional
        default: auth = .unavailable
        }
        var paired: Set<String> = []
        if deviceConfigured {
            for server in servers {
                if case let .ok(value) = await defaults.read(DefaultsKeys.notificationDaemon.key(server.id)),
                   case let .object(dict) = value, !dict.isEmpty, dict["revoked"] != .string("true") {
                    paired.insert(server.id)
                }
            }
        }
        return DiscoveryPushState(registered: status.registered, authorization: auth, relayPairedHostIDs: paired)
    }
}
