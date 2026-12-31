import AppCore
import AppShell
import AppWiring
import Foundation
import ServerUI
import SettingsUI
import ShinAuth
import ShinAuthShared
import ShinConnect
import ShinConnectSSH
import ShinKit
import ShinExtensions
import ShinModels
import ShinPairing
import ShinPlatform
import ShinShared
import ShinStore
import ShinTrace
import UIKit
import UserNotifications

/// The composition root's long-lived services: stores, the one connection pool and the session registry.
@MainActor
final class AppServices {
    let defaults: DefaultsStore
    let keychain: KeychainStore
    let receipt: MigrationReceipt
    let catalog: StoredServerCatalog
    let pool: ConnectionPool
    /// The pool behind the `connect` log (NR-98c): every ensure outcome with its intent and entry.
    let ensurer: LoggedEnsurer
    let registry: OpenSessionRegistry
    let deviceKeys: SecureEnclaveDeviceKeyStore<DeviceHardwareSshBiometricContext>
    let tabSideband: TabSidebandBook
    let discovery: HomeDiscoveryRead
    let discoveryFeed: DiscoveryFeed
    let homePins: PinnedTargetStore
    let homePinService: HomePinService
    let lanGate = LocalNetworkConnectGate(prober: LocalNetworkProber())
    let created = CreatedSessions()
    let paired: PairedComputerStore
    /// NR-99b: the device-key stores, setup, revoke and Hook operations (set once in `make`).
    private(set) var deviceKeyWiring: DeviceKeyWiring!
    var deviceKeySeam: any DeviceKeyStoresSeam { deviceKeyWiring.seam }
    /// The Face ID policy gate, for the per-key "Always ask" switch (NR-99b).
    private(set) var biometrics: BiometricGate!
    /// The last pairing list per computer a Hook reach read (Paired Devices).
    let pairings = HostPairingsBoard()
    let clock = SystemAppClock()
    var preferences: AppPreferences { AppPreferences(defaults: defaults) }
    private var lockRelay: DeviceLockRelay?
    /// NR-100: the one tap trace and diagnostics summary the support page shows; the same trace the registry records.
    let trace: TapTrace
    let diagnostics: SupportDiagnostics
    /// NR-80: the first-launch migration read performed before any destructive recovery (M91/M93).
    let migrationAudit: MigrationAudit
    /// NR-84: the keep-alive warning, driven by the registry's single background grace (#979 PW-C2).
    let keepAlive: BackgroundKeepAliveLifecycleAdapter
    /// NR-86: per-session Mosh bootstrap/selection provider failure board.
    let moshFailures: MoshFailureBoard
    /// PW-D2: network path monitor for the pool's `LivenessGovernor` (kept alive here).
    var pathChanges: NetworkPathChanges?
    /// U24: per-computer Remote screen controls (input mode, quality, pointer size), restored on every open.
    let screenControls: RemoteScreenControlSettingsStore
    /// #979: the one Low Power Mode / thermal / network-cost observer shared by `ConnectionPool`, terminal views,
    /// and Home snapshot pacing.
    let powerState: any PowerStateSource
    /// #979: MetricKit's daily power summaries, kept in the defaults store; started once after launch.
    private(set) var powerMetrics: PowerMetricKitCollector?
    var m5: M5Services!

    private init(
        defaults: DefaultsStore, keychain: KeychainStore, receipt: MigrationReceipt, catalog: StoredServerCatalog,
        pool: ConnectionPool, registry: OpenSessionRegistry,
        deviceKeys: SecureEnclaveDeviceKeyStore<DeviceHardwareSshBiometricContext>,
        tabSideband: TabSidebandBook, discovery: HomeDiscoveryRead, discoveryFeed: DiscoveryFeed,
        paired: PairedComputerStore,
        trace: TapTrace, diagnostics: SupportDiagnostics,
        migrationAudit: MigrationAudit, moshFailures: MoshFailureBoard, keepAlive: BackgroundKeepAliveLifecycleAdapter,
        powerState: any PowerStateSource
    ) {
        self.paired = paired
        self.defaults = defaults
        self.keychain = keychain
        self.receipt = receipt
        self.catalog = catalog
        self.pool = pool
        ensurer = LoggedEnsurer(pool)
        self.registry = registry
        self.deviceKeys = deviceKeys
        self.tabSideband = tabSideband
        self.discovery = discovery
        self.discoveryFeed = discoveryFeed
        let homePinStore = HomePinStore(store: defaults)
        let pinnedTargets = PinnedTargetStore(store: homePinStore)
        self.homePins = pinnedTargets
        self.homePinService = HomePinService(local: pinnedTargets)
        self.trace = trace
        self.diagnostics = diagnostics
        self.migrationAudit = migrationAudit
        self.moshFailures = moshFailures
        screenControls = RemoteScreenControlSettingsStore(defaults: defaults, receipt: receipt)
        self.keepAlive = keepAlive
        self.powerState = powerState
    }

    /// MetricKit delivers at most one payload a day; subscribing costs nothing until then.
    func startPowerMetrics() {
        guard powerMetrics == nil else { return }
        let collector = PowerMetricKitCollector(store: PowerSummaryStore(store: defaults))
        collector.start()
        powerMetrics = collector
    }

    static func make(
        lifecycle: ShellLifecyclePhaseSource, prompts: AppPrompts,
        launchRecovery: LaunchRecovery? = nil
    ) async -> AppServices {
        let launchRecovery = launchRecovery ?? LaunchRecovery()
        let defaultsBackend = UserDefaultsBackend()
        let keychainBackend = SecurityKeychainBackend(groups: AppKeychain.groups())
        let defaults = DefaultsStore(backend: defaultsBackend)
        let keychain = KeychainStore(backend: keychainBackend)
        let diagnostics = SupportDiagnostics()
        let migrationAudit = await AppLaunchMigration.readAndRecord(
            defaultsBackend: defaultsBackend,
            keychain: KeychainHealthScanner(backend: keychainBackend),
            diagnostics: diagnostics)
        LaunchTiming.mark("migration.read")
        let receipt = await defaults.migrationRead().receipt
        let paired = PairedComputerStore(defaults: defaults, receipt: receipt, keychain: keychain)
        let clock = SystemAppClock()
        let trace = TapTrace(store: UserDefaultsTapTraceStore())
        let deviceKeys = await SecureEnclaveDeviceKeyStore.make(
            backend: KeychainDeviceKeyBackend(), lifecycle: lifecycle, clock: clock,
            makeContext: { DeviceHardwareSshBiometricContext() })
        LaunchTiming.mark("deviceKeys.ready")
        let biometrics = BiometricGate(
            settings: DefaultsBiometricSettings(store: defaults), authenticator: SystemDeviceAuthenticator(),
            deviceKeys: deviceKeys, clock: clock, trace: trace, promptText: { purpose in AppPrompts.unlockReason(purpose) })
        let gate = PolicyCredentialGate(gate: biometrics, deviceKeys: deviceKeys, lifecycle: lifecycle, clock: clock)
        let ensure = EnsureServices(
            connector: ChainRunner(dialer: SSHHopDialer(signer: DeviceKeySigners.signer(deviceKeys)), clock: clock),
            knownHosts: StoredKnownHosts(store: defaults, receipt: receipt),
            hostKeyPrompt: HostKeyTrustPrompter(present: { model in await prompts.decideHostKey(model) }),
            gate: gate,
            // #735: stored keys go through the gate with the ensure's intent; a device key reaches the dialer as an
            // authorised signer (one Face ID per connect, none while silent).
            secrets: { intent in
                StoredHopSecrets(keychain: keychain, defaults: defaults, prompt: prompts, intent: intent,
                                 keyAccess: .gate(gate))
            },
            targetCheck: ChainAttachTargetCheck(), lifecycle: lifecycle, clock: clock,
            userWait: DeadlineUserWaitClock(clock: clock), trace: trace)
        // PW-D2 (#979): one power source and one path monitor feed the pool's liveness governor.
        let powerState = ProcessInfoPowerStateSource()
        let pool = ConnectionPool(services: ensure, power: powerState)
        let pathChanges = NetworkPathChanges { Task { await pool.pathChanged() } }
        let attachScope = ScopedAttachServer()
        let logged = LoggedEnsurer(pool, attachScope: attachScope)
        let catalog = StoredServerCatalog(store: defaults, pins: paired)
        let moshFailures = MoshFailureBoard()
        let tabSideband = TabSidebandBook()
        let keepAlive = BackgroundKeepAliveLifecycleAdapter(
            coordinator: BackgroundKeepAliveCoordinator(notifier: UserNotificationBackgroundExpiryNotifier()))
        let registry = OpenSessionRegistry(services: SessionServices(
            ensurer: logged,
            sources: ChainSessionSources(
                delivery: .main,
                rex: AppRexSources.make(),
                serverLookup: { id in await catalog.servers()?.first { $0.id == id } },
                moshFailures: moshFailures,
                sideband: tabSideband
            ),
            servers: catalog,
            workspace: StoredWorkspace(store: defaults, receipt: receipt),
            settings: StoredBackgroundSettings(store: defaults),
            background: AppBackgroundTaskHost(keepAlive: keepAlive),
            access: FixedMultiplexerAccess(.yes),
            traceLifecycle: trace, trace: trace, clock: clock))
        await attachScope.bind(registry)
        let discovery = HomeDiscoveryRead(
            ensurer: logged, pins: { id in await catalog.hostPins(serverID: id) }, sideband: tabSideband,
            onPlatformDetected: { id, platform in
                await ServerPlatformStore.record(serverID: id, platform: platform, defaults: defaults, receipt: receipt)
            })
        let discoveryFeed = DiscoveryFeed(
            read: { server in await discovery.feedRead(server) },
            wouldPrompt: { server in entryReadMetadataWouldPrompt(server) },
            clock: clock,
            sleep: { duration, tolerance in
                try await Task.sleep(for: duration, tolerance: tolerance, clock: .continuous)
            },
            onIdle: { ids in await discovery.releaseChannels(for: ids) }
        )
        let services = AppServices(
            defaults: defaults, keychain: keychain, receipt: receipt, catalog: catalog, pool: pool, registry: registry,
            deviceKeys: deviceKeys, tabSideband: tabSideband, discovery: discovery, discoveryFeed: discoveryFeed,
            paired: paired,
            trace: trace, diagnostics: diagnostics, migrationAudit: migrationAudit,
            moshFailures: moshFailures, keepAlive: keepAlive, powerState: powerState)
        services.pathChanges = pathChanges
        services.m5 = M5Services(
            defaults: defaults, receipt: receipt, keychain: keychain, ensurer: logged, catalog: catalog,
            diagnostics: diagnostics, trace: trace)
        // #723: a password saved while Face ID is off has no biometry flag; while Face ID is on, reading it asks
        // through the gate within the Ask-again window (round 2).
        let protected = await KeychainProtectedPasswordStore.system(
            lifecycle: lifecycle, clock: clock, requiresFaceID: { await biometrics.currentSettings().enabled },
            unlockPlain: { key in await biometrics.unlockForKey(key.id, interactive: true) })
        LaunchTiming.mark("protectedPasswords.ready")
        services.biometrics = biometrics
        services.deviceKeyWiring = makeDeviceKeyWiring(
            defaults: defaults, keychain: keychain, receipt: receipt, deviceKeys: deviceKeys, protected: protected,
            clock: clock, prompts: prompts, ensurer: logged, catalog: catalog, board: services.pairings,
            lanGate: services.lanGate)
        services.lockRelay = DeviceLockRelay(
            center: .default, willLock: UIApplication.protectedDataWillBecomeUnavailableNotification,
            didUnlock: UIApplication.protectedDataDidBecomeAvailableNotification, lifecycle: lifecycle,
            followers: [deviceKeys, protected, biometrics])
#if DEBUG
        DebugLockBridge.install()
#endif
        // TF 161: paired users migrate after the migration read; pending revocations resume once. Both are
        // destructive recovery and never run before `destructiveActionsAllowed` (M91/M93).
        await AppLaunchSequence.runDestructive(
            audit: migrationAudit,
            pairedMigration: { _ = await services.paired.migratePairedUsers() },
            resumeRevocations: {
                await launchRecovery.resumePendingRevocations {
                    let report = try? await services.deviceKeyWiring.setup.resumePendingRevocations()
                    if let report, !(report.completed.isEmpty && report.needsPassword.isEmpty && report.failed.isEmpty) {
                        ConnectLog.note("device key recovery done=\(report.completed.count) waiting=\(report.needsPassword.count) failed=\(report.failed.count)")
                    }
                }
            })
        LaunchTiming.mark("destructive.done")
        // #716: the restore connect runs after Home's first render (AppLaunchSequence.openHome).
        await registry.start(connectRestored: false)
        Task { await registry.run(lifecycle) }
        services.startPowerMetrics()
        return services
    }
}

/// NR-99b: the device-key wiring over the app's own prompts, relay client and private-notification keys.
@MainActor
private func makeDeviceKeyWiring(
    defaults: DefaultsStore, keychain: KeychainStore, receipt: MigrationReceipt, deviceKeys: any DeviceKeyStore,
    protected: any ProtectedPasswordStore, clock: any AppClock, prompts: AppPrompts, ensurer: any ConnectionEnsurer,
    catalog: StoredServerCatalog, board: HostPairingsBoard, lanGate: LocalNetworkConnectGate
) -> DeviceKeyWiring {
    let privacy = PrivateNotifications(
        platform: SharedKeychainPrivacyPlatform(),
        preferences: DefaultsExtensionPreferences(store: defaults, receipt: receipt))
    let relay = AppPush.shared?.client
    return DeviceKeyWiring(DeviceKeyWiring.Inputs(
        defaults: defaults, keychain: keychain, receipt: receipt, deviceKeys: deviceKeys, protected: protected,
        clock: clock, hostKeyPrompt: HostKeyTrustPrompter(present: { model in await prompts.decideHostKey(model) }),
        ensurer: ensurer, servers: { await catalog.servers() ?? [] },
        pins: { id in await catalog.hostPins(serverID: id) },
        askPassword: { server in
            await prompts.ask(.password, for: Hop(
                scope: .target, host: server.host, port: server.port, username: server.username,
                credential: .password(credentialID: server.id)))?.value
        },
        relay: relay, notificationsAllowed: { relay?.freeTier ?? false },
        e2eKey: { hostId in await privacy.ensureKey(hostId) },
        liveActivityLines: { await privacy.liveActivityLines() },
        onPairings: { report in Task { @MainActor in board.put(report) } },
        supported: { DeviceKeyAvailability.system.supported },
        lanGate: lanGate))
}

#if DEBUG
/// AU-1 B scene (Debug builds only): `simctl` cannot lock the simulator, so
/// `xcrun simctl notify_post <udid> net.potafree.shinphony.debug.lock` (or `.unlock`) posts the protected-data
/// notification the device would send on lock (or unlock).
enum DebugLockBridge {
    static let lock = "net.potafree.shinphony.debug.lock"
    static let unlock = "net.potafree.shinphony.debug.unlock"
    private static var installed = false

    @MainActor
    static func install() {
        guard !installed else { return }
        installed = true
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        for name in [lock, unlock] {
            CFNotificationCenterAddObserver(center, nil, { _, _, name, _, _ in
                let locking = (name?.rawValue as String?) == DebugLockBridge.lock
                DispatchQueue.main.async {
                    NotificationCenter.default.post(
                        name: locking ? UIApplication.protectedDataWillBecomeUnavailableNotification
                            : UIApplication.protectedDataDidBecomeAvailableNotification,
                        object: nil)
                }
            }, name as CFString, nil, .deliverImmediately)
        }
    }
}
#endif

/// Background time from UIKit for the sessions the registry keeps alive in the background. The registry is its only
/// caller, and this is the app's only `beginBackgroundTask` (#979 PW-C2, P1-1): one task per background cycle,
/// ended at the 25 s grace, never left for the OS expiry. The keep-alive warning follows the same grace (M9).
final class AppBackgroundTaskHost: BackgroundTaskHost, @unchecked Sendable {
    private let lock = NSLock()
    private var identifier = UIBackgroundTaskIdentifier.invalid
    private let keepAlive: BackgroundKeepAliveLifecycleAdapter

    init(keepAlive: BackgroundKeepAliveLifecycleAdapter) {
        self.keepAlive = keepAlive
    }

    func begin(onExpiring: @escaping @Sendable () -> Void) async -> Bool {
        let identifier = await MainActor.run {
            UIApplication.shared.beginBackgroundTask(withName: "sessions") { [weak self] in
                // UIKit needs the task ended before this handler returns; the registry's own end() is then a no-op.
                self?.endNow()
                onExpiring()
            }
        }
        lock.withLock { self.identifier = identifier }
        return identifier != .invalid
    }

    func end() async {
        if let identifier = take() {
            await MainActor.run { UIApplication.shared.endBackgroundTask(identifier) }
        }
        await keepAlive.graceEnded()
    }

    func graceBegan(_ grace: BackgroundGrace) async {
        await keepAlive.graceBegan(grace)
    }

    func returnedToForeground() async {
        await keepAlive.returnedToForeground()
    }

    private func take() -> UIBackgroundTaskIdentifier? {
        lock.withLock {
            defer { self.identifier = .invalid }
            return self.identifier == .invalid ? nil : self.identifier
        }
    }

    private func endNow() {
        guard let identifier = take() else { return }
        UIApplication.shared.endBackgroundTask(identifier)
    }
}

/// Delivers and clears the local background keep-alive expiry warning via `UNUserNotificationCenter`.
struct UserNotificationBackgroundExpiryNotifier: BackgroundKeepAliveNotifying {
    static let requestIdentifier = "shinphony.backgroundKeepAlive.expiryWarning"

    func showBackgroundExpiryWarning(title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: Self.requestIdentifier, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    func clearBackgroundExpiryWarning() async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.requestIdentifier])
        center.removeDeliveredNotifications(withIdentifiers: [Self.requestIdentifier])
    }
}
