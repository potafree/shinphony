import Foundation
import SettingsUI
import ShinConnect
import ShinAuth
import ShinL10n
import ShinModels
import ShinNotify
import ShinPairing

/// NR-99b: the seam NR-99 left (`DeviceKeyStoresSeam`) over the real stores: device-key removal through
/// `DeviceKeySetup.revoke` and Hook install/check through `HookInstaller` on a fresh SSH shell to the computer.
public final class LiveDeviceKeySeam: DeviceKeyStoresSeam, @unchecked Sendable {
    public typealias PasswordPrompt = @Sendable (ServerProfile) async -> String?

    public let setup: DeviceKeySetup
    private let askPassword: PasswordPrompt
    private let hooks: any HookHostOperating

    /// `askPassword` asks the person for the computer's password before a removal that still needs the computer
    /// (no silent fallback, `revokeHardwareSshKey` in the Flutter build); nil means they cancelled.
    public init(setup: DeviceKeySetup, hooks: any HookHostOperating, askPassword: @escaping PasswordPrompt) {
        self.setup = setup
        self.hooks = hooks
        self.askPassword = askPassword
    }

    public func revoke(_ request: DeviceKeyRevokeRequest) async throws {
        await setup.load()
        guard await setup.lastError == nil else {
            throw DeviceKeySeamError.failed(L10n.Wiring.credentialsUnreadableKeyStays)
        }
        guard let server = await setup.servers.first(where: { $0.id == request.hostId }) else {
            throw DeviceKeySeamError.failed(L10n.Wiring.computerNoLongerSaved)
        }
        guard server.identityKeyId == request.keyId else {
            throw DeviceKeySeamError.failed(DeviceKeySetupError.changedDuringRemoval.description)
        }
        do {
            if try await setup.hasPendingCleanup(server) {
                try await setup.revoke(server, password: "")
                return
            }
            guard let password = await askPassword(server), !password.isEmpty else {
                throw DeviceKeySeamError.failed(L10n.Wiring.removalCancelledKeyStays)
            }
            try await setup.revoke(server, password: password)
        } catch let error as DeviceKeySeamError {
            throw error
        } catch {
            throw DeviceKeySeamError.failed(Self.message(error))
        }
    }

    public func installHook(hostId: String, resetPairing: Bool, progress: @escaping @Sendable (String) -> Void)
        async throws -> String? {
        try await hooks.installHook(hostId: hostId, resetPairing: resetPairing, progress: progress)
    }

    public func checkHook(hostId: String) async throws -> String {
        try await hooks.checkHook(hostId: hostId)
    }

    /// A fixed, user-facing sentence: no host, user, key or secret.
    static func message(_ error: any Error) -> String {
        switch error {
        case DeviceKeySetupError.deviceKey:
            return L10n.Wiring.keyUseFailedNothingChanged
        case let setup as DeviceKeySetupError: return setup.description
        case let network as DeviceKeyRouteNetworkError: return network.description
        case is DeviceKeyStoreError: return L10n.Wiring.credentialsUnreadableNothingChanged
        default: return L10n.App.deviceKeyNotRemoved
        }
    }
}

/// Opens a shell on a saved computer for one Hook operation and closes it afterwards.
public protocol HookHostShells: Sendable {
    func open(_ hostId: String) async throws -> HookHostShell
}

public struct HookHostShell: Sendable {
    public let shell: any HookShell
    public let close: @Sendable () async -> Void

    public init(shell: any HookShell, close: @escaping @Sendable () async -> Void) {
        self.shell = shell
        self.close = close
    }
}

/// A Hook shell over the app's one connect path (M92): an interactive ensure under its own id (`hook:<hostId>`),
/// with the computer's pins while it is pending, disconnected when the operation ends.
public struct EnsuredHookShells: HookHostShells {
    private let ensurer: any ConnectionEnsurer
    private let servers: @Sendable () async -> [ServerProfile]
    private let pins: @Sendable (String) async -> Set<String>?
    private let lanGate: LocalNetworkConnectGate?

    public init(ensurer: any ConnectionEnsurer, servers: @escaping @Sendable () async -> [ServerProfile],
                pins: @escaping @Sendable (String) async -> Set<String>?,
                lanGate: LocalNetworkConnectGate? = nil) {
        self.ensurer = ensurer
        self.servers = servers
        self.pins = pins
        self.lanGate = lanGate
    }

    public func open(_ hostId: String) async throws -> HookHostShell {
        guard let server = await servers().first(where: { $0.id == hostId }) else {
            throw NotificationInstallError(code: "host_not_found")
        }
        let plan: ConnectionPlan
        do {
            plan = try ConnectionPlan(profile: server)
        } catch {
            throw NotificationInstallError(code: "invalid_route")
        }
        let id = "hook:\(hostId)"
        let target = EnsureTarget(id: id, plan: plan, attach: nil, hostPins: await pins(hostId))
        let probeHost = plan.hops.first?.host ?? server.host
        let outcome: EnsureOutcome
        if let lanGate {
            let box = EnsureOutcomeBox()
            let ensurer = ensurer
            let blocked = await lanGate.connect(host: probeHost) {
                let result = await ensurer.ensureConnected(target, intent: .interactive, entry: .retry)
                await box.set(result)
            }
            if blocked != nil {
                throw NotificationInstallError(code: "local_network_denied")
            }
            guard let captured = await box.value else {
                throw NotificationInstallError(code: "connection_failed")
            }
            outcome = captured
        } else {
            outcome = await ensurer.ensureConnected(target, intent: .interactive, entry: .retry)
        }
        switch outcome {
        case let .connected(ensured):
            let ensurer = ensurer
            return HookHostShell(shell: ChainHookShell(connection: ensured.connection),
                                 close: { await ensurer.disconnect(id) })
        case .cancelled:
            throw NotificationInstallError(code: "cancelled")
        default:
            throw NotificationInstallError(code: "connection_failed")
        }
    }
}

private actor EnsureOutcomeBox {
    private(set) var value: EnsureOutcome?
    func set(_ outcome: EnsureOutcome) { value = outcome }
}

/// Settings ▸ Notifications ▸ Set up / Check (NR-68 page) over `HookInstaller` (notification_installer.dart): the
/// computer downloads the signed Hook itself, the pairing code travels on stdin, a check is read-only. The
/// pairing list a reach reads goes to `onPairings` (Paired Devices).
public struct LiveHookHostOperations: HookHostOperating, HookHostStatusOperating {
    private let shells: any HookHostShells
    private let client: any HookNotificationClient
    private let registry: any HookRegistry
    private let privacy: any HookPrivacyStore
    private let catalog: any HookReleaseCatalog
    private let e2eKey: @Sendable (String) async -> String?
    private let liveActivityLines: @Sendable () async -> Bool
    private let onPairings: @Sendable (HostPairingsReport) -> Void
    private let onPlatform: (@Sendable (String, HookPlatform) async -> Void)?

    public init(shells: any HookHostShells, client: any HookNotificationClient, registry: any HookRegistry,
                privacy: any HookPrivacyStore, catalog: any HookReleaseCatalog,
                e2eKey: @escaping @Sendable (String) async -> String? = { _ in nil },
                liveActivityLines: @escaping @Sendable () async -> Bool = { false },
                onPairings: @escaping @Sendable (HostPairingsReport) -> Void = { _ in },
                onPlatform: (@Sendable (String, HookPlatform) async -> Void)? = nil) {
        self.shells = shells
        self.client = client
        self.registry = registry
        self.privacy = privacy
        self.catalog = catalog
        self.e2eKey = e2eKey
        self.liveActivityLines = liveActivityLines
        self.onPairings = onPairings
        self.onPlatform = onPlatform
    }

    public func installHook(hostId: String, resetPairing: Bool, progress: @escaping @Sendable (String) -> Void)
        async throws -> String? {
        let request = HookInstallRequest(hostId: hostId, resetPairing: resetPairing, e2ePublicKey: await e2eKey(hostId),
                                         liveActivityLines: await liveActivityLines())
        return try await run(hostId) { installer in
            try await installer.install(request, progress: progress, onPairings: onPairings)
        }
    }

    public func checkHook(hostId: String) async throws -> String {
        try await run(hostId) { installer in
            try await installer.install(HookInstallRequest(hostId: hostId, checkOnly: true), onPairings: onPairings)
        } ?? L10n.Wiring.hookSetupComplete
    }

    public func checkHookStatus(hostId: String) async throws -> HookStatus {
        let opened: HookHostShell
        do {
            opened = try await shells.open(hostId)
        } catch let error as NotificationInstallError where error.code == "local_network_denied" {
            return HookStatus(
                .unknown,
                failure: .connection,
                diagnostic: "connect · local_network_denied",
                causeText: "\(L10n.Wiring.localNetworkOff)\n\(L10n.Wiring.localNetworkNextStep)"
            )
        } catch {
            return HookStatus(.unknown, failure: .connection, diagnostic: "connect · connection_failed")
        }
        let check = HookHostCheck(shell: opened.shell, catalog: catalog, registry: registry, onPlatform: onPlatform)
        let status = await check.check(hostId)
        await opened.close()
        return status
    }

    public func installHookStatus(hostId: String, progress: @escaping HookInstaller.Progress) async throws -> HookStatus {
        try client.requirePro()
        let opened: HookHostShell
        do {
            opened = try await shells.open(hostId)
        } catch let error as NotificationInstallError {
            throw HookInstallError(error.code)
        } catch {
            throw HookInstallError("connection_failed")
        }
        let installer = HookInstaller(
            shell: opened.shell, client: client, registry: registry, privacy: privacy,
            source: .signedRelease(catalog), onPlatform: onPlatform
        )
        let check = HookHostCheck(shell: opened.shell, catalog: catalog, registry: registry, onPlatform: onPlatform)
        let operation = HookSetupOperation(installer: installer, check: check)
        do {
            let status = try await operation.installAndCheck(hostId, progress: progress)
            await opened.close()
            return status
        } catch {
            await opened.close()
            throw error
        }
    }

    /// A read-only check that returns the pairing list the computer reported (Paired Devices without a cached list);
    /// nil when the check finished without one.
    public func readPairings(hostId: String) async throws -> HostPairingsReport? {
        let box = PairingsBox()
        let forward = onPairings
        _ = try await run(hostId) { installer in
            try await installer.install(HookInstallRequest(hostId: hostId, checkOnly: true), onPairings: { report in
                box.set(report)
                forward(report)
            })
        }
        return box.value
    }

    /// Retires pairings on the computer (Paired Devices ▸ Remove) and returns the list after it.
    public func retirePairings(hostId: String, profiles: [String]) async throws -> HostPairingsReport {
        try await run(hostId) { installer in
            try await installer.retirePairings(hostId: hostId, profiles: profiles, phone: nil)
        }
    }

    private func run<T: Sendable>(_ hostId: String, _ body: (HookInstaller) async throws -> T) async throws -> T {
        try client.requirePro()
        let opened: HookHostShell
        do {
            opened = try await shells.open(hostId)
        } catch let error as NotificationInstallError {
            throw error
        } catch {
            throw NotificationInstallError(code: "connection_failed")
        }
        let installer = HookInstaller(shell: opened.shell, client: client, registry: registry, privacy: privacy,
                                      source: .signedRelease(catalog), onPlatform: onPlatform)
        do {
            let value = try await body(installer)
            await opened.close()
            return value
        } catch let error as HookInstallError {
            await opened.close()
            throw NotificationInstallError(code: error.code)
        } catch {
            await opened.close()
            throw error
        }
    }
}

final class PairingsBox: @unchecked Sendable {
    private let lock = NSLock()
    private var report: HostPairingsReport?
    var value: HostPairingsReport? { lock.withLock { report } }
    func set(_ report: HostPairingsReport) { lock.withLock { self.report = report } }
}

/// `HookNotificationClient` over the app's relay client (`TaskNotificationClient`, NR-64): this build's lane, the
/// relay's one-use pairing code, the opaque installation profile and host revocation.
public struct RelayHookNotificationClient: HookNotificationClient {
    private let relay: TaskNotificationClient

    public init(relay: TaskNotificationClient, allowed: @escaping @Sendable () -> Bool) {
        self.relay = relay
    }

    public var lane: PairingLane { PairingLane(rawValue: relay.lane.rawValue) ?? .production }

    public func requirePro() throws {}

    public func installationProfile(_ hostId: String) async throws -> String {
        try await relay.installationProfile(hostId)
    }

    public func pair(_ hostId: String) async throws -> String {
        try await relay.pair(hostId)
    }

    public func revoke(_ hostId: String) async throws {
        try await relay.revoke(hostId)
    }
}
