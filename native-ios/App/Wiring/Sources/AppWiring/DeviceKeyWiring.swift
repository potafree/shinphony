import Foundation
import SettingsUI
import ShinAuth
import ShinConnect
import ShinConnectSSH
import ShinKit
import ShinL10n
import ShinModels
import ShinNotify
import ShinPairing
import ShinStore

/// NR-99b composition: everything the device-key pages, delete-revoke and Settings ▸ Notifications need, built once
/// from the app's services. The app passes in what only it owns (prompts, the relay client, the e2e key).
public struct DeviceKeyWiring: Sendable {
    public let stores: DeviceKeyStores
    public let observed: ObservedDeviceKeyStore
    public let network: SSHDeviceKeyRouteNetwork
    public let setup: DeviceKeySetup
    public let seam: LiveDeviceKeySeam
    public let hooks: any HookHostOperating
    public let statusHooks: any HookHostStatusOperating
    /// Retires pairings on a computer (Paired Devices ▸ Remove); nil when this build has no notification lane.
    public let retirePairings: (@Sendable (String, [String]) async throws -> HostPairingsReport)?
    /// Reads a computer's pairing list with a read-only check; nil without a notification lane.
    public let readPairings: (@Sendable (String) async throws -> HostPairingsReport?)?

    public struct Inputs: Sendable {
        public var defaults: DefaultsStore
        public var keychain: KeychainStore
        public var receipt: MigrationReceipt
        public var deviceKeys: any DeviceKeyStore
        public var protected: any ProtectedPasswordStore
        public var clock: any AppClock
        public var hostKeyPrompt: any HostKeyTrustPrompt
        public var ensurer: any ConnectionEnsurer
        public var servers: @Sendable () async -> [ServerProfile]
        public var pins: @Sendable (String) async -> Set<String>?
        public var askPassword: @Sendable (ServerProfile) async -> String?
        public var relay: TaskNotificationClient?
        public var notificationsAllowed: @Sendable () -> Bool
        public var e2eKey: @Sendable (String) async -> String?
        public var liveActivityLines: @Sendable () async -> Bool
        public var onPairings: @Sendable (HostPairingsReport) -> Void
        public var supported: @Sendable () async -> Bool
        public var lanGate: LocalNetworkConnectGate?

        public init(defaults: DefaultsStore, keychain: KeychainStore, receipt: MigrationReceipt,
                    deviceKeys: any DeviceKeyStore, protected: any ProtectedPasswordStore, clock: any AppClock,
                    hostKeyPrompt: any HostKeyTrustPrompt, ensurer: any ConnectionEnsurer,
                    servers: @escaping @Sendable () async -> [ServerProfile],
                    pins: @escaping @Sendable (String) async -> Set<String>?,
                    askPassword: @escaping @Sendable (ServerProfile) async -> String?,
                    relay: TaskNotificationClient?, notificationsAllowed: @escaping @Sendable () -> Bool,
                    e2eKey: @escaping @Sendable (String) async -> String?,
                    liveActivityLines: @escaping @Sendable () async -> Bool,
                    onPairings: @escaping @Sendable (HostPairingsReport) -> Void,
                    supported: @escaping @Sendable () async -> Bool,
                    lanGate: LocalNetworkConnectGate? = nil) {
            self.defaults = defaults
            self.keychain = keychain
            self.receipt = receipt
            self.deviceKeys = deviceKeys
            self.protected = protected
            self.clock = clock
            self.hostKeyPrompt = hostKeyPrompt
            self.ensurer = ensurer
            self.servers = servers
            self.pins = pins
            self.askPassword = askPassword
            self.relay = relay
            self.notificationsAllowed = notificationsAllowed
            self.e2eKey = e2eKey
            self.liveActivityLines = liveActivityLines
            self.onPairings = onPairings
            self.supported = supported
            self.lanGate = lanGate
        }
    }

    public init(_ inputs: Inputs) {
        let stores = DeviceKeyStores(defaults: inputs.defaults, keychain: inputs.keychain, receipt: inputs.receipt,
                                     protected: inputs.protected)
        self.stores = stores
        let observed = ObservedDeviceKeyStore(inputs.deviceKeys)
        self.observed = observed
        let distribution = HookDistribution(trust: HookTrustStore(defaults: inputs.defaults, receipt: inputs.receipt))
        let preparer = HookKeyHelperPreparer(distribution: distribution)
        let knownHosts = StoredKnownHosts(store: inputs.defaults, receipt: inputs.receipt)
        let clock = inputs.clock
        let prompt = inputs.hostKeyPrompt
        network = SSHDeviceKeyRouteNetwork(
            connector: ChainRunner(
                dialer: TargetMarkingDialer(SSHHopDialer(signer: DeviceKeySigners.signer(observed))), clock: clock),
            hostKeys: {
                HostKeyTrust(records: knownHosts, prompt: prompt, intent: .interactive,
                             userWait: DeadlineUserWaitClock(clock: clock), clock: clock)
            },
            knownHosts: knownHosts, ordinary: stores.ordinary, keychain: inputs.keychain, preparer: preparer)
        setup = DeviceKeySetup(
            routes: stores.routes, ordinary: stores.ordinary, protected: stores.protected,
            passwordJournal: stores.passwordJournal, migrationJournal: stores.migrationJournal, slots: stores.slots,
            deviceKeys: observed, network: network, metadata: stores.metadata, supported: inputs.supported,
            hooks: preparer)
        if let relay = inputs.relay {
            let operations = LiveHookHostOperations(
                shells: EnsuredHookShells(ensurer: inputs.ensurer, servers: inputs.servers, pins: inputs.pins,
                                          lanGate: inputs.lanGate),
                client: RelayHookNotificationClient(relay: relay, allowed: inputs.notificationsAllowed),
                registry: DefaultsHookRegistry(defaults: inputs.defaults, receipt: inputs.receipt),
                privacy: DefaultsHookPrivacyStore(defaults: inputs.defaults, receipt: inputs.receipt),
                catalog: distribution, e2eKey: inputs.e2eKey, liveActivityLines: inputs.liveActivityLines,
                onPairings: inputs.onPairings, onPlatform: { id, platform in
                    await ServerPlatformStore.record(serverID: id, platform: platform.os, defaults: inputs.defaults, receipt: inputs.receipt)
                })
            hooks = operations
            statusHooks = operations
            retirePairings = { hostId, profiles in try await operations.retirePairings(hostId: hostId, profiles: profiles) }
            readPairings = { hostId in try await operations.readPairings(hostId: hostId) }
        } else {
            let disabled = NoNotificationLaneHooks()
            hooks = disabled
            statusHooks = disabled
            retirePairings = nil
            readPairings = nil
        }
        seam = LiveDeviceKeySeam(setup: setup, hooks: hooks, askPassword: inputs.askPassword)
    }
}

/// A build without a notification lane (no valid `ShinNotificationLane`): Set up / Check say so.
struct NoNotificationLaneHooks: HookHostOperating, HookHostStatusOperating {
    static let code = "notifications_off_in_this_build"

    func installHook(hostId: String, resetPairing: Bool, progress: @escaping @Sendable (String) -> Void) async throws
        -> String? {
        throw NotificationInstallError(code: Self.code)
    }

    func checkHook(hostId: String) async throws -> String {
        throw NotificationInstallError(code: Self.code)
    }

    func checkHookStatus(hostId: String) async throws -> HookStatus {
        HookStatus(.unknown, failure: .command, causeText: L10n.Wiring.hookCheckOff)
    }

    func installHookStatus(hostId: String, progress: @escaping HookInstaller.Progress) async throws -> HookStatus {
        throw HookInstallError(Self.code)
    }
}
