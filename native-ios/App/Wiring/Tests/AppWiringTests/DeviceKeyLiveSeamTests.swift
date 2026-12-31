import AppWiring
import Foundation
import SettingsUI
import ShinAuth
import ShinAuthTesting
import ShinConnect
import ShinKit
import ShinL10n
import ShinModels
import ShinPairing
import ShinPlatform
import ShinStore
import XCTest

/// NR-99b: the live seam replaces NR-99's refusing placeholder (criteria 4 and 5).
final class DeviceKeyLiveSeamTests: XCTestCase {
    struct World {
        let stores: DeviceKeyStores
        let keys: FakeDeviceKeyStore
        let setup: DeviceKeySetup
        let hook: KeysHook
        let network: OneShellNetwork
    }

    private func world(_ servers: [ServerProfile], keyID: DeviceKeyID) async throws -> World {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let stores = DeviceKeyStores(defaults: defaults, keychain: KeychainStore(backend: InMemoryKeychainBackend()),
                                     receipt: receipt, protected: FakeProtectedPasswordStore())
        try await stores.routes.save(servers)
        let keys = FakeDeviceKeyStore()
        _ = await keys.create(keyID, biometry: false)
        try await stores.metadata.save([StoredSshKey(id: keyID.rawValue, name: "Mac mini · This device")])
        let hook = KeysHook()
        let network = OneShellNetwork()
        let setup = DeviceKeySetup(
            routes: stores.routes, ordinary: stores.ordinary, protected: stores.protected,
            passwordJournal: stores.passwordJournal, migrationJournal: stores.migrationJournal, slots: stores.slots,
            deviceKeys: ObservedDeviceKeyStore(keys), network: network, metadata: stores.metadata, supported: { true },
            hooks: FixedPreparer(runner: hook))
        return World(stores: stores, keys: keys, setup: setup, hook: hook, network: network)
    }

    private func keyed(_ keyID: DeviceKeyID) -> ServerProfile {
        ServerProfile(id: "ssh-pair-1", name: "Mac mini", host: "192.0.2.40", port: 22, username: "alice",
                      authMethod: .sshKey, identityKeyId: keyID.rawValue)
    }

    func testRevokeAsksForThePasswordRemovesTheKeyAndRestoresPasswordLogin() async throws {
        let keyID = DeviceKeyID.generate()
        let w = try await world([keyed(keyID)], keyID: keyID)
        let asked = Counter()
        let seam = LiveDeviceKeySeam(setup: w.setup, hooks: NoHookOps(), askPassword: { _ in
            await asked.add()
            return "test password"
        })
        try await seam.revoke(DeviceKeyRevokeRequest(hostId: "ssh-pair-1", keyId: keyID.rawValue))
        let asks = await asked.value
        XCTAssertEqual(asks, 1)
        let revoked = await w.hook.revoked
        XCTAssertEqual(revoked, [keyID.rawValue], "the computer was asked to remove exactly this key")
        let passwords = await w.network.secrets
        XCTAssertEqual(passwords, ["test password"], "the removal signed in with the typed password")
        let routes = try await w.stores.routes.load()
        XCTAssertEqual(routes.first?.authMethod, .password)
        XCTAssertNil(routes.first?.identityKeyId)
        let metadata = try await w.stores.metadata.load()
        XCTAssertEqual(metadata, [])
        let local = await w.keys.publicKey(keyID)
        XCTAssertNil(local.value, "the phone's key is deleted")
    }

    func testCancellingThePasswordChangesNothing() async throws {
        let keyID = DeviceKeyID.generate()
        let w = try await world([keyed(keyID)], keyID: keyID)
        let seam = LiveDeviceKeySeam(setup: w.setup, hooks: NoHookOps(), askPassword: { _ in nil })
        do {
            try await seam.revoke(DeviceKeyRevokeRequest(hostId: "ssh-pair-1", keyId: keyID.rawValue))
            XCTFail("a cancelled password must not report success")
        } catch let error as DeviceKeySeamError {
            XCTAssertEqual(error, .failed("Removal cancelled. The key stays on this device and on the computer."))
        }
        let revoked = await w.hook.revoked
        XCTAssertEqual(revoked, [])
        let routes = try await w.stores.routes.load()
        XCTAssertEqual(routes.first?.identityKeyId, keyID.rawValue)
    }

    func testARefusedRemovalSaysWhyWithoutHostOrSecret() async throws {
        let keyID = DeviceKeyID.generate()
        let w = try await world([keyed(keyID)], keyID: keyID)
        await w.hook.refuse()
        let seam = LiveDeviceKeySeam(setup: w.setup, hooks: NoHookOps(), askPassword: { _ in "test password" })
        do {
            try await seam.revoke(DeviceKeyRevokeRequest(hostId: "ssh-pair-1", keyId: keyID.rawValue))
            XCTFail("a refused revoke must not report success")
        } catch let DeviceKeySeamError.failed(message) {
            XCTAssertEqual(message, "The computer refused the key change (keys_revoke_failed).")
            XCTAssertFalse(message.contains("192.0.2.40") || message.contains("test password"))
        }
        let local = await w.keys.publicKey(keyID)
        XCTAssertNotNil(local.value, "the phone keeps its key when the computer did not confirm")
    }

    /// Criterion 4: Set up / Check run the Hook on the computer instead of refusing.
    func testHookSetupAndCheckRunTheHookOnTheComputer() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let shell = ScriptedShell()
        let reports = Reports()
        let ops = LiveHookHostOperations(
            shells: FixedShells(shell: shell), client: AllowedClient(),
            registry: DefaultsHookRegistry(defaults: defaults, receipt: receipt),
            privacy: DefaultsHookPrivacyStore(defaults: defaults, receipt: receipt),
            catalog: HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt), fetcher: OfflineFetcher()),
            onPairings: { report in Task { await reports.add(report) } })
        do {
            _ = try await ops.checkHook(hostId: "ssh-pair-1")
        } catch let error as NotificationInstallError {
            XCTAssertNotEqual(error.code, "not_available_yet")
        }
        do {
            _ = try await ops.installHook(hostId: "ssh-pair-1", resetPairing: false, progress: { _ in })
        } catch let error as NotificationInstallError {
            XCTAssertNotEqual(error.code, "not_available_yet")
        }
        let commands = shell.commands
        XCTAssertFalse(commands.isEmpty, "Set up and Check reached the computer's shell")
        XCTAssertEqual(shell.closes, 0, "the scripted shell itself is never closed; the opener's close ran instead")
        let closes = await FixedShells.closed.value
        XCTAssertGreaterThanOrEqual(closes, 2, "every operation closes the shell it opened")
    }

    func testHookOperationsRefuseWithoutNotificationAccessBeforeAnySSH() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let shell = ScriptedShell()
        let ops = LiveHookHostOperations(
            shells: FixedShells(shell: shell), client: AllowedClient(allowed: false),
            registry: DefaultsHookRegistry(defaults: defaults, receipt: receipt),
            privacy: DefaultsHookPrivacyStore(defaults: defaults, receipt: receipt),
            catalog: HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt), fetcher: OfflineFetcher()))
        do {
            _ = try await ops.installHook(hostId: "h", resetPairing: false, progress: { _ in })
            XCTFail("no access must refuse")
        } catch let error as NotificationInstallError {
            XCTAssertEqual(error.code, "pro_required")
        }
        XCTAssertEqual(shell.commands, [])
    }

    func testEnsuredHookShellsProbesLocalNetworkGateBeforeConnectingLANHost() async throws {
        let server = ServerProfile(id: "lan-1", name: "Devbox", host: "192.168.200.1", port: 22,
                                   username: "alice", authMethod: .password)
        let events = EventLog()
        let gate = LocalNetworkConnectGate(prober: RecordingLanProber(answer: .granted, log: events))
        let ensurer = RecordingHookEnsurer(
            log: events,
            outcome: .connected(EnsuredConnection(connection: FakeChainConnection(), attach: nil, reused: false)))
        let shells = EnsuredHookShells(ensurer: ensurer, servers: { [server] }, pins: { _ in nil }, lanGate: gate)

        let opened = try await shells.open("lan-1")
        let items = await events.items
        XCTAssertEqual(items, ["probe 192.168.200.1", "ensure hook:lan-1"])
        await opened.close()
        let disconnected = await ensurer.disconnected
        XCTAssertEqual(disconnected, ["hook:lan-1"])
    }

    func testEnsuredHookShellsThrowsLocalNetworkDeniedWithoutDialingWhenGateDenies() async throws {
        let server = ServerProfile(id: "lan-2", name: "Devbox", host: "devbox.local", port: 22,
                                   username: "alice", authMethod: .password)
        let events = EventLog()
        let gate = LocalNetworkConnectGate(prober: RecordingLanProber(answer: .denied, log: events))
        let ensurer = RecordingHookEnsurer(
            log: events,
            outcome: .connected(EnsuredConnection(connection: FakeChainConnection(), attach: nil, reused: false)))
        let shells = EnsuredHookShells(ensurer: ensurer, servers: { [server] }, pins: { _ in nil }, lanGate: gate)

        do {
            _ = try await shells.open("lan-2")
            XCTFail("denied Local Network permission must throw local_network_denied")
        } catch let error as NotificationInstallError {
            XCTAssertEqual(error.code, "local_network_denied")
        }
        let callCount = await ensurer.ensureCount
        XCTAssertEqual(callCount, 0, "a denied probe must never dial")
        let items = await events.items
        XCTAssertEqual(items, ["probe devbox.local"])
    }

    func testEnsuredHookShellsProbesFirstJumpHostWhenServerUsesJumpChain() async throws {
        let server = ServerProfile(
            id: "jump-1", name: "Internal", host: "10.42.0.2", port: 22, username: "alice", authMethod: .password,
            jumpChain: [SshJumpHost(host: "192.168.200.3", port: 22, username: "bastion", authMethod: .password)])
        let events = EventLog()
        let gate = LocalNetworkConnectGate(prober: RecordingLanProber(answer: .granted, log: events))
        let ensurer = RecordingHookEnsurer(
            log: events,
            outcome: .connected(EnsuredConnection(connection: FakeChainConnection(), attach: nil, reused: false)))
        let shells = EnsuredHookShells(ensurer: ensurer, servers: { [server] }, pins: { _ in nil }, lanGate: gate)

        let opened = try await shells.open("jump-1")
        await opened.close()
        let items = await events.items
        XCTAssertEqual(items, ["probe 192.168.200.3", "ensure hook:jump-1"])
    }

    func testCheckHookStatusPreservesLocalNetworkDeniedDiagnosticAndGuidance() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let server = ServerProfile(id: "lan-3", name: "Devbox", host: "192.168.200.4", port: 22,
                                   username: "alice", authMethod: .password)
        let events = EventLog()
        let gate = LocalNetworkConnectGate(prober: RecordingLanProber(answer: .denied, log: events))
        let ensurer = RecordingHookEnsurer(
            log: events,
            outcome: .connected(EnsuredConnection(connection: FakeChainConnection(), attach: nil, reused: false)))
        let shells = EnsuredHookShells(ensurer: ensurer, servers: { [server] }, pins: { _ in nil }, lanGate: gate)
        let ops = LiveHookHostOperations(
            shells: shells, client: AllowedClient(),
            registry: DefaultsHookRegistry(defaults: defaults, receipt: receipt),
            privacy: DefaultsHookPrivacyStore(defaults: defaults, receipt: receipt),
            catalog: HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt), fetcher: OfflineFetcher()))

        let status = try await ops.checkHookStatus(hostId: "lan-3")
        XCTAssertEqual(status.state, .unknown)
        XCTAssertEqual(status.failure, .connection)
        XCTAssertEqual(status.diagnostic, "connect · local_network_denied")
        XCTAssertEqual(status.causeText, "\(L10n.Wiring.localNetworkOff)\n\(L10n.Wiring.localNetworkNextStep)")
    }

    func testInstallHookStatusThrowsLocalNetworkDeniedErrorCode() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let server = ServerProfile(id: "lan-4", name: "Devbox", host: "192.168.200.5", port: 22,
                                   username: "alice", authMethod: .password)
        let events = EventLog()
        let gate = LocalNetworkConnectGate(prober: RecordingLanProber(answer: .denied, log: events))
        let ensurer = RecordingHookEnsurer(
            log: events,
            outcome: .connected(EnsuredConnection(connection: FakeChainConnection(), attach: nil, reused: false)))
        let shells = EnsuredHookShells(ensurer: ensurer, servers: { [server] }, pins: { _ in nil }, lanGate: gate)
        let ops = LiveHookHostOperations(
            shells: shells, client: AllowedClient(),
            registry: DefaultsHookRegistry(defaults: defaults, receipt: receipt),
            privacy: DefaultsHookPrivacyStore(defaults: defaults, receipt: receipt),
            catalog: HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt), fetcher: OfflineFetcher()))

        do {
            _ = try await ops.installHookStatus(hostId: "lan-4", progress: { _ in })
            XCTFail("expected local_network_denied HookInstallError")
        } catch let error as HookInstallError {
            XCTAssertEqual(error.code, "local_network_denied")
        }
    }
}

private struct RecordingLanProber: LocalNetworkProbing {
    let answer: LocalNetworkPermission
    let log: EventLog
    func probe() async -> LocalNetworkPermission { answer }
    func probeIfNeeded(host: String) async -> LocalNetworkPermission {
        await log.add("probe \(host)")
        return answer
    }
}

private actor RecordingHookEnsurer: ConnectionEnsurer {
    private let log: EventLog
    private let outcome: EnsureOutcome
    private(set) var ensureCount = 0
    private(set) var disconnected: [String] = []

    init(log: EventLog, outcome: EnsureOutcome) {
        self.log = log
        self.outcome = outcome
    }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        ensureCount += 1
        await log.add("ensure \(target.id)")
        return outcome
    }

    func disconnect(_ targetID: String) async {
        disconnected.append(targetID)
    }

    func connectionEnded(_ targetID: String) async {}
}

actor Counter {
    private(set) var value = 0
    func add() { value += 1 }
}

actor Reports {
    private(set) var all: [HostPairingsReport] = []
    func add(_ report: HostPairingsReport) { all.append(report) }
}

struct NoHookOps: HookHostOperating {
    func installHook(hostId: String, resetPairing: Bool, progress: @escaping @Sendable (String) -> Void) async throws -> String? { nil }
    func checkHook(hostId: String) async throws -> String { "Setup complete" }
}

/// The verified Hook's `keys revoke` (records ids; can refuse with a `keys_` code).
actor KeysHook: HookCommandRunner {
    private(set) var revoked: [String] = []
    private var refusing = false

    func refuse() { refusing = true }

    func run(_ command: [String], input: String?) async throws -> HookCommandResult {
        guard command == ["keys", "revoke"], let input,
              let object = try? JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any],
              let id = object["id"] as? String else {
            return HookCommandResult(exitCode: 2, stdout: "", stderr: "keys_unexpected")
        }
        if refusing { return HookCommandResult(exitCode: 1, stdout: "", stderr: "keys_revoke_failed") }
        revoked.append(id)
        return HookCommandResult(exitCode: 0, stdout: "{\"schema\":1,\"id\":\"\(id)\",\"state\":\"revoked\"}", stderr: "")
    }
}

struct FixedPreparer: VerifiedHookPreparer {
    let runner: any HookCommandRunner
    func knowsVerifiedHelperHash(_ hash: String) async -> Bool { false }
    func prepare(_ connection: any DeviceKeyRouteConnection, previouslyVerifiedHash: String?) async throws -> VerifiedHook {
        VerifiedHook(runner: runner, helperHash: String(repeating: "a", count: 64))
    }
}

/// A route network that records the secret of each connect and hands out a connection without a Hook of its own.
actor OneShellNetwork: DeviceKeyRouteNetwork {
    private(set) var secrets: [String] = []

    func connect(_ route: ServerProfile, secret: String?, oneTimeJumpPasswords: [String: String]) async throws
        -> any DeviceKeyRouteConnection {
        secrets.append(secret ?? "")
        return ShellConnection()
    }

    func trustedHostKeys(for route: ServerProfile) async throws -> [String] { [] }

    struct ShellConnection: DeviceKeyRouteConnection {
        var hook: any HookCommandRunner { KeysHook() }
        func close() async {}
    }
}

final class ScriptedShell: HookShell, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [String] = []
    private(set) var closes = 0

    var commands: [String] { lock.withLock { recorded } }

    func run(_ command: String, input: String?) async throws -> HookShellResult {
        lock.withLock { recorded.append(command) }
        if command.hasPrefix("uname") { return HookShellResult(code: 0, output: "Darwin\narm64\n/Users/alice\n", error: "") }
        return HookShellResult(code: 1, output: "", error: "")
    }

    func upload(_ path: String, _ bytes: Data) async throws { throw HookShellError.uploadUnavailable }
}

struct FixedShells: HookHostShells {
    static let closed = Counter()
    let shell: ScriptedShell
    func open(_ hostId: String) async throws -> HookHostShell {
        HookHostShell(shell: shell, close: { await FixedShells.closed.add() })
    }
}

struct AllowedClient: HookNotificationClient {
    var allowed = true
    var lane: PairingLane { .sandbox }
    func requirePro() throws { if !allowed { throw NotificationInstallError(code: "pro_required") } }
    func installationProfile(_ hostId: String) async throws -> String { "d" + String(repeating: "0", count: 40) }
    func pair(_ hostId: String) async throws -> String { throw HookInstallError("relay_offline_in_test") }
    func revoke(_ hostId: String) async throws {}
}

struct OfflineFetcher: HookReleaseFetcher {
    func fetch(_ url: URL, limit: Int) async throws -> Data { throw HookInstallError("offline_in_test") }
}
