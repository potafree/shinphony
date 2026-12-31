import AppCore
import Dispatch
import Foundation
import Inventory
import ShinL10n
import os
import Sessions
import ShinConnect
import ShinKit
import ShinModels

/// The home list's read of one computer: a silent connection of its own (never a prompt), then its tmux, zellij,
/// screen, byobu and hc sessions. What it finds, or why it could not, is kept per computer for the tree.
public actor HomeDiscoveryRead {
    public typealias Pins = @Sendable (String) async -> Set<String>?

    public static var unreachable: String { L10n.Wiring.discoveryUnreachable }
    public static var unreadable: String { L10n.Wiring.discoveryUnreadable }

    public private(set) var discovered: [String: TreeDiscovery] = [:]
    /// The session managers each computer had at its last read (what New session can offer).
    public private(set) var managers: [String: Set<RemoteSessionManager>] = [:]
    /// Computers whose last silent read stopped at a host key to trust or a credential to enter.
    public private(set) var needsUser: Set<String> = []
    /// Why each computer's last connect or read failed; gone with the next one that works (#740).
    public private(set) var failures: [String: ConnectFailure] = [:]
    /// Phase 2 (#835): per-provider outcome of each computer's last successful read, so a partial failure or an
    /// empty / missing probe is never confused with "the person removed every pin".
    public private(set) var providerStatus: [String: [RemoteSessionManager: ProviderReadStatus]] = [:]
    /// OD-5 (#913): each computer's own herdr-core id, learned from its last hc read.
    public private(set) var knownCoreIds: [String: String] = [:]
    /// The saved computers (`keep(only:)`); nil until the app says.
    private var saved: Set<String>?
    /// The last raw hc answer per computer, so OD-5 can be recomputed without asking the host again.
    private var hcSnapshots: [String: HcHomeSnapshot] = [:]
    private var railReadEpoch: [String: UInt64] = [:]
    private var railReadSequence: UInt64 = 0
    private var railProofs: [String: (profile: ServerProfile, targets: [RemoteSessionTarget])] = [:]

    private var deadProofs: [String: (profile: ServerProfile, proof: ServerDiscoveryProof)] = [:]

    /// Kept separately from the last displayed inventory: an in-flight, failed or superseded read
    /// cannot authorize removal, even when Home still shows an earlier successful list.
    public func deadSessionProofs(for servers: [ServerProfile]) -> [String: ServerDiscoveryProof] {
        Dictionary(uniqueKeysWithValues: servers.compactMap { server in
            guard let accepted = deadProofs[server.id], accepted.profile == server else { return nil }
            return (server.id, accepted.proof)
        })
    }

    /// Only the latest accepted read of the same saved profile supplies positive proof.
    public func railVerifiedTargets(for servers: [ServerProfile]) -> [String: [RemoteSessionTarget]] {
        Dictionary(uniqueKeysWithValues: servers.compactMap { server in
            guard let proof = railProofs[server.id], proof.profile == server else { return nil }
            return (server.id, proof.targets)
        })
    }
    private let ensurer: any ConnectionEnsurer
    private let pins: Pins
    private let onPlatformDetected: (@Sendable (String, String) async -> Void)?
    private let sideband: TabSidebandBook?
    private let treeStore: HerdrTreeStore
    private let capabilitiesCache = RemoteShellCapabilitiesCache<ObjectIdentifier>()
    private var hostChannels: [String: HostChannels] = [:]

    public init(ensurer: any ConnectionEnsurer, pins: @escaping Pins, sideband: TabSidebandBook? = nil,
                treeStore: HerdrTreeStore = .shared, onPlatformDetected: (@Sendable (String, String) async -> Void)? = nil) {
        self.ensurer = ensurer
        self.pins = pins
        self.onPlatformDetected = onPlatformDetected
        self.sideband = sideband
        self.treeStore = treeStore
    }

    /// The computer's shared control transport (PW-D2): the read takes a lease on it and returns it after.
    public static func role(serverID: String) -> EnsureRole { .service(serverID: serverID) }

    public static func ensureID(serverID: String) -> String { role(serverID: serverID).poolKey }

    public func read(_ server: ServerProfile) async -> EntryReadOutcome {
        await read(server, intent: .silent, entry: .poll)
    }

    public func feedRead(_ server: ServerProfile) async -> DiscoveryReadResult {
        let outcome = await read(server, intent: .silent, entry: .poll)
        return DiscoveryReadResult(
            outcome: outcome,
            discovery: discovered[server.id],
            needsUser: needsUser.contains(server.id),
            failure: failures[server.id],
            refederated: discovered
        )
    }

    public func releaseChannels(for serverIDs: Set<String>) async {
        for id in serverIDs {
            if let existing = hostChannels.removeValue(forKey: id) {
                await existing.close()
            }
            await capabilitiesCache.invalidate(for: id)
        }
    }

    /// The person asked for this computer (Save of a new one, or a tap on its header): one foreground connect that may
    /// show the host-key trust page or a credential prompt once, then the read. Cancel leaves it asking to connect.
    public func connect(_ server: ServerProfile) async -> EntryReadOutcome {
        await read(server, intent: .interactive, entry: .tap)
    }

    /// After Save: a new computer connects in the foreground; an edited one waits for the next silent read.
    public func saved(_ server: ServerProfile, isNew: Bool) async -> EntryReadOutcome? {
        isNew ? await connect(server) : nil
    }

    /// The computers whose header says "Tap to connect": the silent read needs the person, or reading them would
    /// prompt (a protected credential) and nothing was read yet.
    public func asksToConnect(_ servers: [ServerProfile]) -> Set<String> {
        Set(servers.filter { server in
            needsUser.contains(server.id) || (entryReadMetadataWouldPrompt(server) && discovered[server.id] == nil)
        }.map(\.id))
    }

    private func read(_ server: ServerProfile, intent: ConnectIntent, entry: EnsureEntry) async -> EntryReadOutcome {
        railReadSequence += 1
        let epoch = railReadSequence
        let treeEpoch = treeStore.beginEpoch()
        railReadEpoch[server.id] = epoch
        deadProofs[server.id] = nil
        func clearRailProof() {
            if railReadEpoch[server.id] == epoch { railProofs[server.id] = nil }
        }
        if intent == .silent, let loan = await sideband?.borrow(serverID: server.id) {
            let capture = HcHomeCapture(treeStore: treeStore, serverID: server.id, startedEpoch: treeEpoch)
            let result = await collect(for: server.id, on: loan.connection, capture: capture)
            await loan.release()
            let allFailed = result.availableManagers.isEmpty && result.sessions.isEmpty && !result.failures.isEmpty
            if !allFailed {
                return applyReadResult(result, capture: capture, server: server, railEpoch: epoch)
            }
            if let stale = hostChannels.removeValue(forKey: server.id) {
                await stale.close()
            }
        }
        let capture = HcHomeCapture(treeStore: treeStore, serverID: server.id, startedEpoch: treeEpoch)
        guard let plan = try? ConnectionPlan(profile: server) else {
            clearRailProof()
            capture.markStale()
            discovered[server.id] = TreeDiscovery(failure: Self.unreadable)
            return .failed
        }
        let target = EnsureTarget(
            role: Self.role(serverID: server.id), plan: plan, attach: nil, hostPins: await pins(server.id))
        let leased = await ensurer.lease(target, intent: intent, entry: entry)
        let outcome: EnsureOutcome
        switch leased {
        case let .leased(lease): outcome = .connected(lease.ensured)
        case let .unavailable(other): outcome = other
        }
        switch outcome {
        case let .connected(ensured):
            let result = await collect(for: server.id, on: ensured.connection, capture: capture)
            await leased.lease?.release()
            return applyReadResult(result, capture: capture, server: server, railEpoch: epoch)
        case let .failed(failure):
            clearRailProof()
            capture.markStale()
            if intent == .interactive, Self.isUntrusted(failure) {
                if discovered[server.id] == nil { needsUser.insert(server.id) }
                return .noInventory
            }
            needsUser.remove(server.id)
            discovered[server.id] = TreeDiscovery(failure: Self.unreachable)
            if case let .connect(cause) = failure.cause { failures[server.id] = cause } else { failures[server.id] = nil }
            return .failed
        case .needsUser:
            clearRailProof()
            capture.markStale()
            failures[server.id] = nil
            needsUser.insert(server.id)
            return .noInventory
        case .cancelled, .held, .targetGone:
            clearRailProof()
            if intent == .interactive, discovered[server.id] == nil { needsUser.insert(server.id) }
            return .noInventory
        }
    }

    private func applyReadResult(
        _ result: RemoteSessionDiscoveryResult, capture: HcHomeCapture, server: ServerProfile, railEpoch: UInt64
    ) -> EntryReadOutcome {
        let serverID = server.id
        if railReadEpoch[serverID] == railEpoch {
            let targets = result.sessions.filter { $0.manager != .hc &&
                result.availableManagers.contains($0.manager) && result.failures[$0.manager] == nil }
            railProofs[serverID] = (server, targets)
            // Preserve provider outcomes and raw targets from this epoch together. Refederation
            // can hide a live peer from Home, and an older reply can still update display data.
            let succeeded = Set(Self.providerStatus(result).compactMap { manager, status in
                status == .succeeded ? manager : nil
            })
            let live = result.sessions.filter { succeeded.contains($0.manager) }
            let hcSnapshot = succeeded.contains(.hc) ? capture.snapshot : nil
            let peers = HcProvider.parseMachines(hcSnapshot?.result.value["machines"])
            deadProofs[serverID] = (server, ServerDiscoveryProof(
                succeededManagers: succeeded, liveTargets: live, hostCoreID: hcSnapshot?.coreId,
                connectedHcPeers: Set(peers.filter(\.isConnected).map(\.name)), hcTreeEpoch: capture.epoch))
        }
        needsUser.remove(serverID)
        failures[serverID] = nil
        if let snapshot = capture.snapshot {
            hcSnapshots[serverID] = snapshot
            knownCoreIds[serverID] = snapshot.coreId
        } else {
            if result.failures[.hc] != nil { capture.markStale() }
            hcSnapshots[serverID] = nil
            knownCoreIds[serverID] = nil
        }
        discovered[serverID] = TreeDiscovery(targets: result.sessions)
        refederate()
        managers[serverID] = result.availableManagers
        providerStatus[serverID] = Self.providerStatus(result)
        return result.availableManagers.isEmpty && result.sessions.isEmpty ? .noInventory : .read
    }

    /// Reads every computer whose credentials need no prompt, at once (pull to refresh).
    public func readAll(_ servers: [ServerProfile]) async {
        await withTaskGroup(of: Void.self) { group in
            for server in servers where !entryReadMetadataWouldPrompt(server) {
                group.addTask { _ = await self.read(server) }
            }
        }
    }

    public func keep(only ids: Set<String>) {
        saved = ids
        let removed = Set(hostChannels.keys).subtracting(ids)
        for id in removed {
            if let existing = hostChannels.removeValue(forKey: id) {
                Task { await existing.close() }
            }
        }
        Task { await capabilitiesCache.keep(only: ids) }
        knownCoreIds = knownCoreIds.filter { ids.contains($0.key) }
        hcSnapshots = hcSnapshots.filter { ids.contains($0.key) }
        discovered = discovered.filter { ids.contains($0.key) }
        managers = managers.filter { ids.contains($0.key) }
        needsUser = needsUser.filter { ids.contains($0) }
        failures = failures.filter { ids.contains($0.key) }
        providerStatus = providerStatus.filter { ids.contains($0.key) }
        railProofs = railProofs.filter { ids.contains($0.key) }
        deadProofs = deadProofs.filter { ids.contains($0.key) }
        railReadEpoch = railReadEpoch.filter { ids.contains($0.key) }
        refederate()
    }

    /// The peer machines (name, host, `core.id`) a hub named in its last hc read; empty before one (#958 PR C).
    public func hubMachines(serverID: String) -> [HcMachineView] {
        guard let snapshot = hcSnapshots[serverID] else { return [] }
        return HcProvider.parseMachines(snapshot.result.value["machines"])
    }

    /// F8: the saved computer a terminal's files live on, by exact `core.id` only (`FederatedServerResolver`).
    public func federatedServer(
        for target: RemoteSessionTarget?, sessionServerID: String, servers: [ServerProfile]
    ) -> FederatedServerResolution {
        FederatedServerResolver.resolve(
            target: target, sessionServerID: sessionServerID, hubMachines: hubMachines(serverID: sessionServerID),
            knownCoreIds: knownCoreIds, servers: servers)
    }

    /// OD-5: the core ids of the other saved computers, or nil while one of them was never read (a federated root
    /// could then be that computer's own terminal: it stays off Home, so nothing is ever listed twice).
    func duplicateCoreIds(excluding serverID: String) -> Set<String>? {
        guard let saved else { return nil }
        var ids: Set<String> = []
        for other in saved where other != serverID {
            if let core = knownCoreIds[other] {
                ids.insert(core)
            } else if discovered[other]?.failure != nil || discovered[other] == nil {
                return nil
            }
        }
        return ids
    }

    /// Re-parses every computer's last hc answer with the current OD-5 duplicates (no host is asked).
    private func refederate() {
        for (serverID, snapshot) in hcSnapshots {
            guard let found = discovered[serverID], found.failure == nil,
                  let targets = try? HcProvider.parseSnapshot(
                      snapshot.hello.value, snapshot.result.value, windows: snapshot.windows,
                      duplicateMachineCoreIds: duplicateCoreIds(excluding: serverID))
            else { continue }
            let others = found.targets.filter { $0.manager != .hc }
            discovered[serverID] = TreeDiscovery(targets: others + targets)
        }
    }

    /// Classifies one read's providers: a listed manager succeeded, a reported failure failed, and anything else
    /// was not probed (a missing capability is not an empty result).
    static func providerStatus(_ result: RemoteSessionDiscoveryResult) -> [RemoteSessionManager: ProviderReadStatus] {
        var status: [RemoteSessionManager: ProviderReadStatus] = [:]
        for manager in RemoteSessionManager.allCases {
            if result.failures[manager] != nil {
                status[manager] = .failed
            } else if result.availableManagers.contains(manager) {
                status[manager] = .succeeded
            } else {
                status[manager] = .notProbed
            }
        }
        return status
    }

    /// The person rejected (or closed) the trust page: not a failure of the computer, it still asks to connect.
    static func isUntrusted(_ failure: EnsureFailure) -> Bool {
        guard case let .connect(connect) = failure.cause else { return false }
        return connect.cause == .hostKeyUntrusted
    }

    private func collect(
        for serverID: String, on connection: any ChainConnection, capture: HcHomeCapture?
    ) async -> RemoteSessionDiscoveryResult {
        if treeStore === HerdrTreeStore.shared {
            HerdrHelperSeedStore.shared.register(serverID: serverID, plan: connection.plan)
        }
        let generation = ObjectIdentifier(connection as AnyObject)
        let channels: HostChannels
        if let existing = hostChannels[serverID], existing.generation == generation {
            channels = existing
        } else {
            if let stale = hostChannels.removeValue(forKey: serverID) {
                await stale.close()
            }
            let created = HostChannels(generation: generation)
            hostChannels[serverID] = created
            channels = created
        }

        let capabilities = await capabilitiesCache.capabilities(for: serverID, generation: generation) { command in
            let result = try await ChainExec.run(command, on: connection, limit: 64 * 1024)
            return RemotePlatformCommandResult(exitCode: Int(result.status ?? -1), stdout: result.output)
        }

        if let platform = capabilities.platform, saved?.contains(serverID) != false, hostChannels[serverID] === channels {
            await onPlatformDetected?(serverID, platform)
        }
        return await RemoteSessionDiscovery.collect(
            capabilities: capabilities,
            loadLegacy: {
                guard capabilities.supportsPosix else { return "" }
                return try await channels.runPosix(RemoteSessionDiscovery.posixCommand, on: connection)
            },
            loadHc: { windows in
                try await channels.readHcTargets(on: connection, windows: windows, capture: capture)
            }
        )
    }

    static func collect(
        on connection: any ChainConnection, capture: HcHomeCapture? = nil
    ) async -> RemoteSessionDiscoveryResult {
        let capabilities = await RemoteShellCapabilities.detect { command in
            let result = try await ChainExec.run(command, on: connection, limit: 64 * 1024)
            return RemotePlatformCommandResult(exitCode: Int(result.status ?? -1), stdout: result.output)
        }
        return await RemoteSessionDiscovery.collect(
            capabilities: capabilities,
            loadLegacy: { try await ChainExec.run(RemoteSessionDiscovery.posixCommand, on: connection).output },
            loadHc: { windows in try await HcSnapshotRead.targets(on: connection, windows: windows, capture: capture) })
    }
}

private actor HostChannels {
    let generation: ObjectIdentifier
    private var posixRunner: PersistentCommandRunner?
    private var hcStream: HerdrHelpersStream?
    private var hcWindows: Bool?

    init(generation: ObjectIdentifier) {
        self.generation = generation
    }

    func runPosix(_ command: String, on connection: any ChainConnection) async throws -> String {
        let runner: PersistentCommandRunner
        if let existing = posixRunner {
            runner = existing
        } else {
            let created = PersistentCommandRunner(
                open: {
                    let channel = try await connection.exec("/bin/sh")
                    return ChainPersistentShellChannel(channel: channel)
                },
                defaultTimeout: 8.0
            )
            posixRunner = created
            runner = created
        }
        do {
            return try await runner.run(command, timeout: 8.0).output
        } catch SidebandError.timeout {
            throw RemoteProbeTimeout()
        } catch SidebandError.channelDied, SidebandError.openFailed {
            await runner.close()
            if posixRunner === runner { posixRunner = nil }
            return try await ChainExec.run(command, on: connection).output
        }
    }

    func readHcTargets(
        on connection: any ChainConnection, windows: Bool, capture: HcHomeCapture?
    ) async throws -> [RemoteSessionTarget] {
        let stream: HerdrHelpersStream
        if let existing = hcStream, hcWindows == windows {
            stream = existing
        } else {
            hcStream?.close()
            let created = HerdrHelpersStream(windows: windows, connection: { connection })
            hcStream = created
            hcWindows = windows
            stream = created
        }
        let reply = try await stream.exchangeSnapshot("terminal.list", HerdrRPCPayload(["all": true]))
        let targets = try HcProvider.parseSnapshot(reply.hello.value, reply.result.value, windows: windows)
        capture?.keep(HcHomeSnapshot(hello: reply.hello, result: reply.result, windows: windows))
        return targets
    }

    func close() async {
        let runner = posixRunner
        posixRunner = nil
        await runner?.close()
        hcStream?.close()
        hcStream = nil
        hcWindows = nil
    }
}

/// One computer's raw hc answer (`hello` + `terminal.list`).
struct HcHomeSnapshot: Sendable {
    let hello: HerdrRPCPayload
    let result: HerdrRPCPayload
    let windows: Bool
    var coreId: String? { (hello.value["core"] as? [String: Any])?["id"] as? String }
}

/// Keeps the hc answer a Home read saw.
final class HcHomeCapture: @unchecked Sendable {
    private let lock = NSLock()
    private var value: HcHomeSnapshot?
    var snapshot: HcHomeSnapshot? { lock.withLock { value } }
    private let treeStore: HerdrTreeStore?
    private let serverID: String?
    let epoch: UInt64?

    init(treeStore: HerdrTreeStore? = nil, serverID: String? = nil, startedEpoch: UInt64? = nil) {
        self.treeStore = treeStore
        self.serverID = serverID
        epoch = startedEpoch ?? treeStore?.beginEpoch()
    }

    func markStale() {
        guard let treeStore, let serverID, let epoch else { return }
        treeStore.markStale(for: RemoteSessionTarget(manager: .hc, name: ""), serverID: serverID,
                            startedEpoch: epoch)
    }

    func keep(_ snapshot: HcHomeSnapshot) {
        lock.withLock { value = snapshot }
        guard let treeStore, let serverID, let epoch, let coreID = snapshot.coreId else { return }
        let target = RemoteSessionTarget(manager: .hc, name: "", hcCoreId: coreID, hcWindows: snapshot.windows)
        HerdrTreeList.record(snapshot.result.value, for: target, serverID: serverID,
                             source: .discoveryRead, startedEpoch: epoch, store: treeStore)
    }
}

/// One hc JSON-RPC call over a signed-in chain.
public enum HcCall {
    public struct Unsupported: Error, Equatable, Sendable {}

    /// `terminal.run` for a New session request (NR-31): the created terminal's target.
    public static func create(
        _ request: RemoteSessionCreateRequest, on connection: any ChainConnection, windows: Bool = false
    ) async throws -> RemoteSessionTarget {
        let reply = try await HcSnapshotRead.call(
            method: "terminal.run", params: HcProvider.runParams(request), on: connection, windows: windows)
        guard let core = reply.hello["core"] as? [String: Any], let coreId = core["id"] as? String,
              let target = HcProvider.parseRunReply(reply.result, coreId: coreId, windows: windows)
        else { throw Unsupported() }
        return target
    }

    /// `terminal.label` to pin or unpin an hc terminal on the host (ready for Wave 2 App wiring).
    public static func setPinned(
        address: String, pinned: Bool, on connection: any ChainConnection, windows: Bool = false
    ) async throws -> RemoteSessionTarget {
        let params = try HcProvider.pinParams(address: address, pinned: pinned)
        let reply = try await HcSnapshotRead.call(
            method: HcProvider.labelMethod, params: params, on: connection, windows: windows)
        guard let core = reply.hello["core"] as? [String: Any], let coreId = core["id"] as? String,
              let target = HcProvider.parseRenameReply(reply.result, coreId: coreId, windows: windows)
        else { throw Unsupported() }
        return target
    }

    /// `hc read --lines <N> <address>` over an existing chain connection (ready for Wave 2 History viewer).
    public static func readHistory(
        address: String, lines: Int = 200, on connection: any ChainConnection,
        windows: Bool = false, session: String = "default", socket: String? = nil
    ) async throws -> String {
        let cmd = try HcProvider.readHistoryCommand(
            address, lines: lines, windows: windows, session: session, socket: socket)
        return try await ChainExec.run(cmd, on: connection, limit: HcProvider.maxResponseBytes).output
    }
}

enum HcSnapshotRead {
    /// Home's list. With no capture, or before OD-5 knows the other computers, federated roots stay off Home.
    static func targets(
        on connection: any ChainConnection, windows: Bool, capture: HcHomeCapture? = nil
    ) async throws -> [RemoteSessionTarget] {
        let snapshot = try await call(method: "terminal.list", params: ["all": true], on: connection, windows: windows)
        let targets = try HcProvider.parseSnapshot(snapshot.hello, snapshot.result, windows: windows)
        capture?.keep(HcHomeSnapshot(
            hello: HerdrRPCPayload(snapshot.hello), result: HerdrRPCPayload(snapshot.result), windows: windows))
        return targets
    }

    static func call(
        method: String, params: [String: Any], on connection: any ChainConnection, windows: Bool,
        session: String = "default", socket: String? = nil
    ) async throws -> HcSnapshot {
        let request = HcParams(value: params)
        let channel = try await connection.exec(
            try HcProvider.connectCommand(windows: windows, session: session, socket: socket))
        let queue = DispatchQueue(label: "net.potafree.shinphony.hc-read")
        let transport = ByteChannelTransport(channel: channel, delivery: queue)
        let snapshot: HcSnapshot
        do {
            snapshot = try await withCheckedThrowingContinuation { continuation in
                queue.async {
                    let client = HcLineClient(transport: transport)
                    client.fetchSnapshot(method: method, params: request.value) { result in
                        withExtendedLifetime(client) {
                            continuation.resume(with: result.map { HcSnapshot(hello: $0.hello, result: $0.result) })
                        }
                    }
                }
            }
        } catch {
            await channel.close()
            throw error
        }
        await channel.close()
        return snapshot
    }
}

struct HcParams: @unchecked Sendable {
    let value: [String: Any]
}

struct HcSnapshot: @unchecked Sendable {
    let hello: [String: Any]
    let result: [String: Any]
}

/// Logs every `ensureConnected` with its intent, entry and outcome kind (subsystem `net.potafree.shinphony`, category
/// `connect`), so a simulator run can be read with `log show`. Only the ensure id's kind and the outcome are logged:
/// never a host, user, password or key.
public struct LoggedEnsurer: ConnectionEnsurer {
    static let log = Logger(subsystem: "net.potafree.shinphony", category: "connect")
    private let base: any ConnectionEnsurer
    private let attachScope: ScopedAttachServer?

    public init(_ base: any ConnectionEnsurer, attachScope: ScopedAttachServer? = nil) {
        self.base = base
        self.attachScope = attachScope
    }

    public func lease(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> LeaseOutcome {
        let id = Self.idKind(target.id)
        let intentName = Self.intentName(intent)
        Self.log.info("lease start id=\(id, privacy: .public) intent=\(intentName, privacy: .public) entry=\(entry.code, privacy: .public)")
        let outcome = await base.lease(target, intent: intent, entry: entry)
        let kind = outcome.lease.map { $0.reused ? "connected-reused" : "connected" } ?? {
            if case let .unavailable(other) = outcome { return Self.kind(other) }
            return "connected"
        }()
        Self.log.info("lease end id=\(id, privacy: .public) outcome=\(kind, privacy: .public)")
        return outcome
    }

    public func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        let id = Self.idKind(target.id)
        let intentName = Self.intentName(intent)
        Self.log.info("ensure start id=\(id, privacy: .public) intent=\(intentName, privacy: .public) entry=\(entry.code, privacy: .public)")
        let started = ContinuousClock.now
        let serverID = await attachScope?.resolve(target)
        let outcome = await ScopedAttachServer.$serverID.withValue(serverID) {
            await base.ensureConnected(target, intent: intent, entry: entry)
        }
        let elapsed = (ContinuousClock.now - started).components
        let ms = elapsed.seconds * 1000 + elapsed.attoseconds / 1_000_000_000_000_000
        Self.log.info("ensure end id=\(id, privacy: .public) intent=\(intentName, privacy: .public) entry=\(entry.code, privacy: .public) outcome=\(Self.kind(outcome), privacy: .public) ms=\(ms, privacy: .public)")
        return outcome
    }

    public func disconnect(_ targetID: String) async {
        Self.log.info("disconnect id=\(Self.idKind(targetID), privacy: .public)")
        await base.disconnect(targetID)
    }

    public func connectionEnded(_ targetID: String) async {
        await base.connectionEnded(targetID)
    }

    /// `service`, `transfer`, `screen` or `session` (the transport's role), plus a short hash so one computer's lines
    /// can be followed without its id.
    public static func idKind(_ id: String) -> String {
        let role = EnsureRole(poolKey: id)
        let kind = role.transportClass == .interactive ? "session" : role.transportClass.rawValue
        let hash = id.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 }
        return "\(kind)#\(String(hash % 0x10000, radix: 16))"
    }

    public static func intentName(_ intent: ConnectIntent) -> String {
        intent == .interactive ? "interactive" : "silent"
    }

    public static func kind(_ outcome: EnsureOutcome) -> String {
        switch outcome {
        case let .connected(ensured): return ensured.reused ? "connected-reused" : "connected"
        case let .needsUser(scope): return "needs_user(\(String(describing: scope)))"
        case .cancelled: return "cancelled"
        case let .held(hold): return "held(\(hold.rawValue))"
        case .targetGone: return "target_gone"
        case let .failed(failure):
            switch failure.cause {
            case let .connect(connect): return "failed(\(connect.cause.rawValue))"
            case .targetUnconfirmed: return "failed(target_unconfirmed)"
            }
        }
    }
}

/// The steps of a home connect that are not an ensure (save, sheet, prompt), in the same log category.
public enum ConnectLog {
    public static func note(_ step: String) {
        LoggedEnsurer.log.info("\(step, privacy: .public)")
    }
}
