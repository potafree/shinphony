import Foundation
import ShinL10n
import ShinNotify

public struct NotificationHostInput: Equatable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum NotificationHostStatus: Equatable, Sendable {
    case notSetUp
    case queued(detail: String)
    case running(detail: String)
    case ready
    case readyWithNote(detail: String)
    case failed(detail: String)

    public var headline: String {
        switch self {
        case .notSetUp: return L10n.Settings.statusNotSetUp
        case .queued: return L10n.Settings.statusQueued
        case .running: return L10n.Settings.statusSettingUp
        case .ready, .readyWithNote: return L10n.Settings.statusReady
        case .failed: return L10n.Settings.statusNeedsAttention
        }
    }

    public var detail: String? {
        switch self {
        case .notSetUp, .ready: return nil
        case .queued(let text), .running(let text), .readyWithNote(let text), .failed(let text): return text
        }
    }

    public var stopsPolling: Bool {
        switch self {
        case .notSetUp, .ready, .readyWithNote, .failed: return true
        case .queued, .running: return false
        }
    }
}

public struct NotificationInstallError: Error, Equatable, Sendable {
    public let code: String
    public init(code: String) { self.code = code }
}

public var notificationDeniedMessage: String { L10n.Settings.notifNotAllowed }
public var liveActivityLinesCaption: String { L10n.Settings.notifUnencrypted }
public var olderHookE2ECaption: String { L10n.Settings.notifUpdateHook }
public var unableToRefreshHostProgressMessage: String { L10n.Settings.errRefresh }
public func notificationInstallErrorMessage(code: String) -> String {
    switch code {
    case "no_supported_agents":
        return L10n.Settings.errNoAgent
    case "existing_codex_notify", "existing_shinphony_config":
        return L10n.Settings.errExisting
    case "codex_config_changed", "invalid_install_record":
        return L10n.Settings.errCodexChanged
    case "pairing_needs_reconciliation", "busy_or_interrupted_install":
        return L10n.Settings.errInterrupted(SettingsDeviceCopy.currentDeviceName)
    case "relay_http_401", "relay_http_403":
        return L10n.Settings.errUnauthorized
    case "unsafe_state_directory", "unsafe_state_directory_acl",
         "credentials_unsafe_acl", "credentials_unsafe_owner",
         "unsafe_path_or_permissions":
        return L10n.Settings.errPermissions
    case "host_download_failed":
        return L10n.Settings.errDownload(SettingsDeviceCopy.currentDeviceName)
    case "unsupported_platform":
        return L10n.Settings.errUnsupportedHost
    case "local_network_denied":
        return "\(L10n.Wiring.localNetworkOff)\n\(L10n.Wiring.localNetworkNextStep)"
    default:
        if code.hasPrefix("unsafe_remote_path") {
            return notificationInstallErrorMessage(code: "unsafe_state_directory")
        }
        if code.hasPrefix("unsafe_state_directory") || code.hasPrefix("credentials_unsafe") {
            return notificationInstallErrorMessage(code: "unsafe_state_directory")
        }
        return L10n.Settings.errCode(code)
    }
}

/// App-owned per-host setup work, independent of the settings page route
/// (#1031): each computer tracks its own lifecycle concurrently, duplicate
/// starts on the same running computer are ignored, and reopening Settings
/// restores every known host state without silent SSH probes (M28).
@MainActor
public final class NotificationBackgroundSetupTask {
    public struct HostState: Equatable, Sendable {
        public var hostId: String
        public var hostName: String
        public var running: Bool
        public var failed: Bool
        public var complete: Bool
        public var message: String?
        public var lastProgress: String?
        public var failureCode: String?
        public var resolvedStatus: NotificationHostStatus?

        public init(
            hostId: String,
            hostName: String,
            running: Bool = false,
            failed: Bool = false,
            complete: Bool = false,
            message: String? = nil,
            lastProgress: String? = nil,
            failureCode: String? = nil,
            resolvedStatus: NotificationHostStatus? = nil
        ) {
            self.hostId = hostId
            self.hostName = hostName
            self.running = running
            self.failed = failed
            self.complete = complete
            self.message = message
            self.lastProgress = lastProgress
            self.failureCode = failureCode
            self.resolvedStatus = resolvedStatus
        }
    }

    public private(set) var hostStates: [String: HostState] = [:]
    private var generations: [String: UInt64] = [:]
    private var lastUpdatedHostId: String?
    private var listeners: [UUID: () -> Void] = [:]

    public init() {}

    public func state(for hostId: String) -> HostState? {
        hostStates[hostId]
    }

    public func isRunning(hostId: String) -> Bool {
        hostStates[hostId]?.running == true
    }

    public var hasRunningHost: Bool {
        hostStates.values.contains { $0.running }
    }

    public var running: Bool { hasRunningHost }
    public var hostId: String? { lastUpdatedHostId }
    public var hostName: String? { lastUpdatedHostId.flatMap { hostStates[$0]?.hostName } }
    public var failed: Bool { lastUpdatedHostId.flatMap { hostStates[$0]?.failed } ?? false }
    public var complete: Bool { lastUpdatedHostId.flatMap { hostStates[$0]?.complete } ?? false }
    public var message: String? { lastUpdatedHostId.flatMap { hostStates[$0]?.message } }
    public var lastProgress: String? { lastUpdatedHostId.flatMap { hostStates[$0]?.lastProgress } }
    public var failureCode: String? { lastUpdatedHostId.flatMap { hostStates[$0]?.failureCode } }

    @discardableResult
    public func addListener(_ listener: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        listeners[token] = listener
        return token
    }

    public func removeListener(_ token: UUID) {
        listeners[token] = nil
    }

    public func start(
        hostId: String,
        hostName: String,
        operation: @escaping (String, @escaping @Sendable (String) -> Void) async throws -> String?
    ) async {
        guard !isRunning(hostId: hostId) else { return }
        let generation = generations[hostId, default: 0] &+ 1
        generations[hostId] = generation
        lastUpdatedHostId = hostId
        hostStates[hostId] = HostState(
            hostId: hostId,
            hostName: hostName,
            running: true,
            failed: false,
            complete: false,
            message: L10n.Settings.preparingHost(hostName),
            lastProgress: L10n.Settings.preparingSetup,
            failureCode: nil,
            resolvedStatus: nil)
        notify()
        do {
            let receipt = try await operation(hostName) { [weak self] value in
                Task { @MainActor [weak self] in
                    guard let self, self.generations[hostId] == generation,
                          var current = self.hostStates[hostId] else { return }
                    current.lastProgress = value
                    current.message = L10n.Settings.progressMessage(value)
                    self.hostStates[hostId] = current
                    self.lastUpdatedHostId = hostId
                    self.notify()
                }
            }
            guard generations[hostId] == generation, var current = hostStates[hostId] else { return }
            current.running = false
            current.complete = receipt == nil
            current.message = receipt ?? L10n.Settings.completeCheck
            hostStates[hostId] = current
            lastUpdatedHostId = hostId
        } catch {
            guard generations[hostId] == generation, var current = hostStates[hostId] else { return }
            current.running = false
            current.failed = true
            let code: String
            switch error {
            case let install as NotificationInstallError: code = install.code
            case let relay as RelayError: code = "notification_\(relay.code)"
            case is ProRequiredError: code = "pro_required"
            default:
                code = "unexpected_"
                    + String(describing: type(of: error)).filter { $0.isLetter || $0.isNumber || $0 == "_" }
            }
            current.failureCode = code
            current.message = L10n.Settings.couldNotFinish(code, current.lastProgress ?? L10n.Settings.preparingSetup)
            hostStates[hostId] = current
            lastUpdatedHostId = hostId
        }
        notify()
    }

    public func recordResolvedStatus(_ status: NotificationHostStatus, for hostId: String, hostName: String) {
        guard !isRunning(hostId: hostId) else { return }
        if status == .notSetUp {
            guard hostStates.removeValue(forKey: hostId) != nil else { return }
            if lastUpdatedHostId == hostId { lastUpdatedHostId = hostStates.keys.sorted().first }
            notify()
            return
        }
        var current = hostStates[hostId] ?? HostState(hostId: hostId, hostName: hostName)
        guard current.resolvedStatus != status else { return }
        current.resolvedStatus = status
        hostStates[hostId] = current
        lastUpdatedHostId = hostId
        notify()
    }

    public func clearHost(_ hostId: String) {
        generations[hostId, default: 0] &+= 1
        let removed = hostStates.removeValue(forKey: hostId) != nil
        if lastUpdatedHostId == hostId {
            lastUpdatedHostId = hostStates.keys.sorted().first
        }
        if removed { notify() }
    }

    public func clearAll() {
        for key in hostStates.keys {
            generations[key, default: 0] &+= 1
        }
        let hadEntries = !hostStates.isEmpty
        hostStates.removeAll()
        lastUpdatedHostId = nil
        if hadEntries { notify() }
    }

    private func notify() {
        for listener in listeners.values { listener() }
    }
}

public struct NotificationSettingsActions: Sendable {
    public var requestPermission: @Sendable () async -> Bool = { false }
    public var permissionDeniedNow: @Sendable () async -> Bool = { false }
    public var registerDevice: @Sendable (String) async throws -> Void = { _ in }
    public var pair: @Sendable (String) async throws -> String = { _ in "" }
    public var revokeHost: @Sendable (String) async throws -> Void = { _ in }
    public var disableDevice: @Sendable () async throws -> Void = {}
    public var install: @Sendable (String, Bool, @escaping @Sendable (String) -> Void) async throws -> String? = { _, _, _ in nil }
    public var checkHost: @Sendable (String) async throws -> String = { _ in "Setup complete" }
    public var helperReady: @Sendable (String) -> Bool = { _ in true }
    public var onHelperSetup: (@Sendable (String) async -> Void)?
    public var onBuy: @Sendable () -> Void = {}
    public var onOpenSystemSettings: @Sendable () -> Void = {}
    public var onPopHome: @Sendable () -> Void = {}
    public var copyPairingCode: @Sendable (String) -> Void = { _ in }
    public var onOtherPairings: @Sendable (String) -> Void = { _ in }

    public init(
        requestPermission: @escaping @Sendable () async -> Bool = { false },
        permissionDeniedNow: @escaping @Sendable () async -> Bool = { false },
        registerDevice: @escaping @Sendable (String) async throws -> Void = { _ in },
        pair: @escaping @Sendable (String) async throws -> String = { _ in "" },
        revokeHost: @escaping @Sendable (String) async throws -> Void = { _ in },
        disableDevice: @escaping @Sendable () async throws -> Void = {},
        install: @escaping @Sendable (String, Bool, @escaping @Sendable (String) -> Void) async throws -> String? = { _, _, _ in nil },
        checkHost: @escaping @Sendable (String) async throws -> String = { _ in "Setup complete" },
        helperReady: @escaping @Sendable (String) -> Bool = { _ in true },
        onHelperSetup: (@Sendable (String) async -> Void)? = nil,
        onBuy: @escaping @Sendable () -> Void = {},
        onOpenSystemSettings: @escaping @Sendable () -> Void = {},
        onPopHome: @escaping @Sendable () -> Void = {},
        copyPairingCode: @escaping @Sendable (String) -> Void = { _ in },
        onOtherPairings: @escaping @Sendable (String) -> Void = { _ in }
    ) {
        self.requestPermission = requestPermission
        self.permissionDeniedNow = permissionDeniedNow
        self.registerDevice = registerDevice
        self.pair = pair
        self.revokeHost = revokeHost
        self.disableDevice = disableDevice
        self.install = install
        self.checkHost = checkHost
        self.helperReady = helperReady
        self.onHelperSetup = onHelperSetup
        self.onBuy = onBuy
        self.onOpenSystemSettings = onOpenSystemSettings
        self.onPopHome = onPopHome
        self.copyPairingCode = copyPairingCode
        self.onOtherPairings = onOtherPairings
    }
}

public enum NotificationSetupRequestOutcome: Equatable, Sendable {
    case needsConsent
    case helperSetup
    case started
    case buyPrompt
    case ignored
}

/// The notification settings page model (NR-68). Every side effect goes
/// through `NotificationSettingsActions`; NR-99 wires those to ShinNotify,
/// the push platform and the host installer. Nothing here ever holds the
/// relay owner credential: pairing codes are kept out of every visible text.
@MainActor
public final class NotificationSettingsModel {
    public static func setupConsentTitle(hostName: String) -> String { L10n.Settings.setUpHostTitle(hostName) }
    public static var setupConsentMessage: String {
        L10n.Settings.setUpHostMessage(SettingsDeviceCopy.currentDeviceName)
    }

    public let hosts: [NotificationHostInput]
    public let freeTier: Bool
    public private(set) var hasPro: Bool
    public let requiresInvitation: Bool
    public let autoStart: Bool
    public private(set) var configured: Bool
    public private(set) var hasCredentials: Bool
    public let setupTask: NotificationBackgroundSetupTask
    private var changeObservers: [UUID: () -> Void] = [:]

    public var inviteText = ""
    public var resetPairing = false
    public var isForeground = true
    public var e2eSupported: Bool?
    public var liveActivityLines = false
    public var otherPairingsCounts: [String: Int] = [:]
    public var busy: Bool { deviceBusy }
    public private(set) var deviceMessage = ""
    public private(set) var permissionDenied = false
    public private(set) var awaitingConsentHostId: String?

    private let actions: NotificationSettingsActions
    private var deviceBusy = false
    private var checkingHostIds: Set<String> = []
    private var mutatingHostIds: Set<String> = []
    private var taskManagedHostIds: Set<String> = []
    private var statuses: [String: NotificationHostStatus]
    private var pollingStopped: Set<String> = []
    private var pairingCodes: [String: String] = [:]
    private var taskListener: UUID?

    public init(
        hosts: [NotificationHostInput],
        freeTier: Bool,
        hasPro: Bool,
        requiresInvitation: Bool,
        configured: Bool,
        hasCredentials: Bool,
        autoStart: Bool = false,
        initialStatuses: [String: NotificationHostStatus] = [:],
        actions: NotificationSettingsActions,
        setupTask: NotificationBackgroundSetupTask = NotificationBackgroundSetupTask()
    ) {
        self.hosts = hosts
        self.freeTier = freeTier
        self.hasPro = hasPro
        self.requiresInvitation = requiresInvitation
        self.configured = configured
        self.hasCredentials = hasCredentials
        self.autoStart = autoStart
        self.statuses = initialStatuses
        self.actions = actions
        self.setupTask = setupTask
        attachToSetupTask()
    }

    public func attachToSetupTask() {
        guard taskListener == nil else { return }
        taskListener = setupTask.addListener { [weak self] in
            guard let self else { return }
            self.syncSetupFromTask()
            self.notifyChange()
        }
        syncSetupFromTask()
    }

    public func detachFromSetupTask() {
        if let token = taskListener {
            taskListener = nil
            setupTask.removeListener(token)
        }
    }

    public var allowed: Bool { freeTier || hasPro }
    public var showsPurchasePrompt: Bool { !allowed }
    public var showsInvitationField: Bool { requiresInvitation && !configured }
    public var showsOpenSystemSettings: Bool { permissionDenied }
    public var showsOlderHookCaption: Bool { e2eSupported == false }
    public var canDisableDevice: Bool { hasCredentials }
    public var canCopyPairingCode: Bool { !pairingCodes.isEmpty }
    public func canCopyPairingCode(hostId: String) -> Bool { pairingCodes[hostId] != nil }

    public var hasActiveBackgroundSetup: Bool {
        if setupTask.hasRunningHost { return true }
        return hosts.contains {
            switch status(for: $0.id) {
            case .queued, .running: return true
            case .notSetUp, .ready, .readyWithNote, .failed: return false
            }
        }
    }

    public func status(for hostId: String) -> NotificationHostStatus {
        statuses[hostId] ?? .notSetUp
    }

    public func canSetup(hostId: String) -> Bool {
        guard allowed, !deviceBusy, !mutatingHostIds.contains(hostId), !setupTask.isRunning(hostId: hostId) else {
            return false
        }
        switch status(for: hostId) {
        case .notSetUp, .failed: return true
        case .queued, .running, .ready, .readyWithNote: return false
        }
    }

    public func canPair(hostId: String) -> Bool {
        allowed && configured
    }

    public var allVisibleText: [String] {
        var texts: [String] = []
        if hasActiveBackgroundSetup { texts.append(L10n.Settings.backgroundSetupNotice) }
        if !deviceMessage.isEmpty { texts.append(deviceMessage) }
        for host in hosts {
            texts.append(host.name)
            texts.append(status(for: host.id).headline)
            if let detail = status(for: host.id).detail { texts.append(detail) }
        }
        texts.append(liveActivityLinesCaption)
        if showsOlderHookCaption { texts.append(olderHookE2ECaption) }
        if permissionDenied { texts.append(notificationDeniedMessage) }
        return texts
    }

    public func activatePurchasePrompt() {
        actions.onBuy()
    }

    public func openSystemSettings() {
        actions.onOpenSystemSettings()
    }

    public func otherPairingsCount(for hostId: String) -> Int {
        guard configured else { return 0 }
        return otherPairingsCounts[hostId] ?? 0
    }

    public func activateOtherPairings(hostId: String) {
        guard otherPairingsCount(for: hostId) > 0 else { return }
        actions.onOtherPairings(hostId)
    }

    public func refreshEntitlement(hasPro: Bool) {
        self.hasPro = hasPro
        if !allowed {
            setupTask.clearAll()
            taskManagedHostIds.removeAll()
            for host in hosts {
                switch status(for: host.id) {
                case .ready, .readyWithNote, .queued, .running:
                    statuses[host.id] = .notSetUp
                case .notSetUp, .failed:
                    break
                }
            }
            pairingCodes = [:]
        }
        notifyChange()
    }

    @discardableResult
    public func enableNotifications(invite: String) async -> Bool {
        guard allowed else {
            actions.onBuy()
            return false
        }
        guard !deviceBusy else { return false }
        deviceBusy = true
        defer { deviceBusy = false }
        let granted = await actions.requestPermission()
        guard granted else {
            permissionDenied = true
            deviceMessage = notificationDeniedMessage
            notifyChange()
            return false
        }
        do {
            try await actions.registerDevice(invite)
            configured = true
            hasCredentials = true
            permissionDenied = false
            inviteText = ""
            deviceMessage = L10n.Settings.deviceRegistered
            notifyChange()
            return true
        } catch {
            deviceMessage = serviceErrorMessage(error)
            if deviceMessage == notificationDeniedMessage { permissionDenied = true }
            notifyChange()
            return false
        }
    }

    public func pair(hostId: String) async {
        guard allowed else { actions.onBuy(); return }
        guard !deviceBusy, !mutatingHostIds.contains(hostId) else { return }
        mutatingHostIds.insert(hostId)
        defer { mutatingHostIds.remove(hostId) }
        do {
            let code = try await actions.pair(hostId)
            if !code.isEmpty { pairingCodes[hostId] = code }
            deviceMessage = L10n.Settings.pairingCodeReady
        } catch {
            deviceMessage = serviceErrorMessage(error)
        }
        notifyChange()
    }

    public func copyPairingCode(hostId: String) {
        guard let code = pairingCodes[hostId] else { return }
        actions.copyPairingCode(code)
    }

    public func revoke(hostId: String) async {
        guard !deviceBusy, !mutatingHostIds.contains(hostId) else { return }
        mutatingHostIds.insert(hostId)
        defer { mutatingHostIds.remove(hostId) }
        do {
            try await actions.revokeHost(hostId)
            pairingCodes[hostId] = nil
            taskManagedHostIds.remove(hostId)
            setupTask.clearHost(hostId)
            setStatus(.notSetUp, hostId: hostId, recordInTask: false)
            deviceMessage = L10n.Settings.hostRevoked
        } catch {
            deviceMessage = serviceErrorMessage(error)
        }
        notifyChange()
    }

    public func disableDevice() async {
        guard !deviceBusy else { return }
        deviceBusy = true
        defer { deviceBusy = false }
        do {
            try await actions.disableDevice()
            configured = false
            hasCredentials = false
            pairingCodes = [:]
            taskManagedHostIds.removeAll()
            setupTask.clearAll()
            statuses.removeAll()
            pollingStopped.removeAll()
            deviceMessage = L10n.Settings.registrationRemoved
        } catch {
            deviceMessage = serviceErrorMessage(error)
        }
        notifyChange()
    }

    public func checkHostStatus(hostId: String) async {
        guard allowed else { actions.onBuy(); return }
        await performCheck(hostId: hostId)
    }

    public func refreshHostProgress(hostId: String) async {
        guard isForeground, allowed, !deviceBusy,
              !setupTask.isRunning(hostId: hostId),
              !checkingHostIds.contains(hostId),
              !pollingStopped.contains(hostId) else { return }
        let status = status(for: hostId)
        switch status {
        case .queued, .running: break
        case .notSetUp, .ready, .readyWithNote, .failed: return
        }
        await performCheck(hostId: hostId)
    }

    public func requestSetup(hostId: String) async -> NotificationSetupRequestOutcome {
        guard allowed else {
            actions.onBuy()
            return .buyPrompt
        }
        guard !setupTask.isRunning(hostId: hostId) else { return .ignored }
        switch status(for: hostId) {
        case .running, .queued: return .ignored
        case .notSetUp, .ready, .readyWithNote, .failed: break
        }
        if actions.onHelperSetup != nil && !actions.helperReady(hostId) {
            await actions.onHelperSetup?(hostId)
            guard actions.helperReady(hostId) else { return .helperSetup }
        }
        awaitingConsentHostId = hostId
        notifyChange()
        return .needsConsent
    }

    public func cancelConsent(hostId: String) {
        if awaitingConsentHostId == hostId { awaitingConsentHostId = nil }
        notifyChange()
    }

    public func startAutoSetupIfNeeded(hostId: String) async {
        guard autoStart, canSetup(hostId: hostId) else { return }
        if actions.onHelperSetup != nil && !actions.helperReady(hostId) {
            await actions.onHelperSetup?(hostId)
            guard actions.helperReady(hostId) else { return }
        }
        await confirmSetup(hostId: hostId)
    }

    public func confirmSetup(hostId: String) async {
        guard allowed, !setupTask.isRunning(hostId: hostId), !deviceBusy, !mutatingHostIds.contains(hostId) else {
            return
        }
        if awaitingConsentHostId == hostId { awaitingConsentHostId = nil }
        guard let host = hosts.first(where: { $0.id == hostId }) else { return }
        if !configured {
            guard await enableNotifications(invite: inviteText) else { return }
        }
        let previousState = setupTask.state(for: hostId)
        let reset = resetPairing
            || (previousState?.failed == true && previousState?.failureCode == "pairing_needs_reconciliation")
        let install = actions.install
        await setupTask.start(hostId: hostId, hostName: host.name) { _, progress in
            try await install(hostId, reset, progress)
        }
        guard let hostState = setupTask.state(for: hostId) else {
            notifyChange()
            return
        }
        if hostState.failed {
            let code = displayCode(hostState.failureCode ?? "unknown")
            let detail = notificationInstallErrorMessage(code: code)
            setStatus(.failed(detail: detail), hostId: hostId)
            deviceMessage = code == "local_network_denied" ? detail : (hostState.message ?? "")
        } else if hostState.complete {
            setStatus(.ready, hostId: hostId)
            deviceMessage = L10n.Settings.completeUnverified
        } else if let receipt = hostState.message, !receipt.isEmpty {
            setStatus(.queued(detail: receipt), hostId: hostId)
        }
        notifyChange()
    }

    private func displayCode(_ code: String) -> String {
        code.hasPrefix("notification_") ? String(code.dropFirst("notification_".count)) : code
    }

    private func performCheck(hostId: String) async {
        guard !deviceBusy, !checkingHostIds.contains(hostId) else { return }
        checkingHostIds.insert(hostId)
        defer { checkingHostIds.remove(hostId) }
        do {
            let result = try await actions.checkHost(hostId)
            setStatus(Self.classifyCheckResult(result), hostId: hostId)
        } catch let error as NotificationInstallError {
            if error.code == "service_not_configured" {
                setStatus(.notSetUp, hostId: hostId)
            } else {
                setStatus(.failed(detail: notificationInstallErrorMessage(code: error.code)), hostId: hostId)
            }
        } catch {
            setStatus(.failed(detail: unableToRefreshHostProgressMessage), hostId: hostId)
        }
        let status = status(for: hostId)
        if status.stopsPolling { pollingStopped.insert(hostId) }
        notifyChange()
    }

    static func classifyCheckResult(_ result: String) -> NotificationHostStatus {
        if result.hasPrefix("Setup complete") { return .ready }
        if result.hasPrefix("Installation in progress:") || result.hasPrefix("Setup is running") {
            return .running(detail: result)
        }
        if result.hasPrefix("Setup queued") { return .queued(detail: result) }
        if (result.hasPrefix("The server has accepted ") && result.contains(" setup."))
            || result.contains("accepted setup") {
            return .queued(detail: result)
        }
        if result.hasPrefix("No setup requested yet") { return .notSetUp }
        if result.hasPrefix("Codex shared background server detected or enabled.")
            || result.hasPrefix("Codex backend could not be fully verified.") {
            return .readyWithNote(detail: result)
        }
        if result.contains("The local service is running.") {
            return .readyWithNote(detail: result)
        }
        return .failed(detail: result)
    }

    private func statusFromTaskState(_ state: NotificationBackgroundSetupTask.HostState) -> NotificationHostStatus {
        if state.running {
            return .running(detail: state.lastProgress ?? L10n.Settings.settingUpEllipsis)
        }
        if let resolved = state.resolvedStatus {
            return resolved
        }
        if state.failed {
            let code = state.failureCode ?? "unknown"
            return .failed(detail: notificationInstallErrorMessage(code: displayCode(code)))
        }
        if state.complete {
            return .ready
        }
        if let message = state.message, !message.isEmpty {
            return .queued(detail: message)
        }
        return .notSetUp
    }

    private func syncSetupFromTask() {
        for host in hosts {
            if let state = setupTask.state(for: host.id) {
                taskManagedHostIds.insert(host.id)
                let next = statusFromTaskState(state)
                statuses[host.id] = next
                if next.stopsPolling {
                    pollingStopped.insert(host.id)
                } else {
                    pollingStopped.remove(host.id)
                }
            } else if taskManagedHostIds.remove(host.id) != nil {
                statuses[host.id] = .notSetUp
                pollingStopped.insert(host.id)
            }
        }
    }

    private func setStatus(_ status: NotificationHostStatus, hostId: String, recordInTask: Bool = true) {
        statuses[hostId] = status
        if status.stopsPolling { pollingStopped.insert(hostId) } else { pollingStopped.remove(hostId) }
        guard recordInTask else { return }
        if status != .notSetUp { taskManagedHostIds.insert(hostId) }
        let hostName = hosts.first(where: { $0.id == hostId })?.name ?? hostId
        setupTask.recordResolvedStatus(status, for: hostId, hostName: hostName)
    }

    private func serviceErrorMessage(_ error: Error) -> String {
        switch error {
        case let install as NotificationInstallError:
            return notificationInstallErrorMessage(code: install.code)
        case let relay as RelayError:
            switch relay.code {
            case "permission_denied": return notificationDeniedMessage
            case "permission_request_failed":
                return L10n.Settings.errNotifPermission
            case "registration_pending":
                return L10n.Settings.errNoPush
            case "invalid_invite":
                return L10n.Settings.errInvitation
            case "http_401":
                return L10n.Settings.errAuthorization
            case "http_403":
                return L10n.Settings.errRelayRejected
            case "http_429":
                return L10n.Settings.errTooMany
            default:
                return L10n.Settings.errStoppedCode(relay.code)
            }
        case is ProRequiredError:
            return L10n.Settings.errRelayRejected
        default:
            return L10n.Settings.errStopped
        }
    }

    @discardableResult
    public func addChangeObserver(_ observer: @escaping () -> Void) -> UUID {
        let token = UUID()
        changeObservers[token] = observer
        return token
    }

    public func removeChangeObserver(_ token: UUID) {
        changeObservers[token] = nil
    }

    public func refreshPermissionDenied() async {
        permissionDenied = await actions.permissionDeniedNow()
        if !permissionDenied, deviceMessage == notificationDeniedMessage {
            deviceMessage = ""
        }
        notifyChange()
    }

    private func notifyChange() {
        for observer in changeObservers.values { observer() }
    }
}
