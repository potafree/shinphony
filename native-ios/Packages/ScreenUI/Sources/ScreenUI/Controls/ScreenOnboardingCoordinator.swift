import Foundation
import ShinKit
import ShinL10n

/// A host setup gap the phone can close over SSH, as opposed to a transient link error (which only needs Reconnect).
public enum ScreenSetupRequirement: Sendable, Equatable {
    case needsHookInstall
    case needsHookUpdate
    case needsAppInstall
    case switchedOff
    case needsPermissions(ScreenHostPlatform)

    /// From a Hook `reason` code (`screen arm` refusal); `nil` for codes the phone cannot fix.
    public init?(reason: String, platform: ScreenHostPlatform) {
        switch reason {
        case "not-installed": self = .needsAppInstall
        case "host-off": self = .switchedOff
        case "permission-missing": self = .needsPermissions(platform)
        default: return nil
        }
    }

    public init?(appState: HookAppState, platform: ScreenHostPlatform) {
        switch appState {
        case .noHook: self = .needsHookInstall
        case .hookTooOld: self = .needsHookUpdate
        case .notInstalled: self = .needsAppInstall
        case .switchedOff: self = .switchedOff
        case .needsGrants: self = .needsPermissions(platform)
        case .updateAvailable, .ready, .unknown: return nil
        }
    }
}

/// What a status-sheet setup row asks the host to do.
public enum ScreenSetupAction: Sendable, Equatable {
    case installHookAndApp
    case turnOn
    case showPermissionPrompt
}

public enum ScreenOnboardingStep: Sendable, Hashable, CaseIterable {
    case hook
    case app
    case permission
}

public enum ScreenOnboardingStepState: Sendable, Equatable {
    case pending
    case active
    case done
}

public enum ScreenOnboardingPhase: Sendable, Equatable {
    case idle
    case running
    case waitingForPermission
    case timedOut
    case failed(String)
    case connected
}

/// One tap on the inline setup card: installs what is missing over SSH (Hook helper, then `app ensure --enable`),
/// asks the computer for the screen permission once, then watches `screen status` at 1 Hz and hands over to the
/// session as soon as the host is ready. Time, SSH and Hook install are injected, so tests run on a `ManualClock`.
@MainActor
public final class ScreenOnboardingCoordinator {
    public typealias RemoteProvider = @Sendable () async throws -> any ScreenHostRemoteTransporting

    public let hostName: String
    public let platform: ScreenHostPlatform
    private let platformProvider: (@MainActor () -> ScreenHostPlatform)?
    public var resolvedPlatform: ScreenHostPlatform { platformProvider?() ?? platform }
    public let requirement: ScreenSetupRequirement
    public private(set) var phase: ScreenOnboardingPhase = .idle
    public var onChange: (@MainActor () -> Void)?

    private var steps: [ScreenOnboardingStep: ScreenOnboardingStepState] = [:]
    private var isForeground = true
    private var runTask: Task<Void, Never>?
    private var promptTask: Task<Void, Never>?
    private let clock: any AppClock
    private let remoteProvider: RemoteProvider
    private let installHook: @Sendable () async throws -> Void
    private let onReady: @MainActor () -> Void
    private let watchInterval: Duration
    private let watchWindow: Duration

    private struct Failure: Error {
        let message: String
    }

    public init(
        hostName: String,
        platform: ScreenHostPlatform,
        requirement: ScreenSetupRequirement,
        clock: any AppClock,
        remote: @escaping RemoteProvider,
        installHook: @escaping @Sendable () async throws -> Void,
        onReady: @escaping @MainActor () -> Void,
        watchInterval: Duration = .seconds(1),
        watchWindow: Duration = .seconds(120),
        platformProvider: (@MainActor () -> ScreenHostPlatform)? = nil
    ) {
        self.hostName = hostName
        self.platform = platform
        self.platformProvider = platformProvider
        self.requirement = requirement
        self.clock = clock
        self.remoteProvider = remote
        self.installHook = installHook
        self.onReady = onReady
        self.watchInterval = watchInterval
        self.watchWindow = watchWindow
    }

    /// The permission row exists where the OS asks for one (Mac, Linux); Windows needs none.
    public var showsPermissionStep: Bool {
        let current = resolvedPlatform
        return current == .macOS || current == .linux || (current == .unknown && requirement == .needsPermissions(current))
    }

    public func stepState(_ step: ScreenOnboardingStep) -> ScreenOnboardingStepState {
        steps[step] ?? .pending
    }

    /// Foreground only: the watcher neither polls nor spends its 120 s while the app is not active.
    public func applyLifecyclePhase(_ lifecycle: LifecyclePhase) {
        isForeground = lifecycle == .active
    }

    public func start() {
        launch(resetSteps: true) { [self] remote in
            try await runSetup(remote)
        }
    }

    /// After a timeout (or any quiet pause): looks again and, if still not ready, keeps watching.
    public func checkAgain() {
        launch(resetSteps: false) { [self] remote in
            let status = try await fetchStatus(remote)
            try await settle(remote, status: status, prompt: false)
        }
    }

    /// Asks the computer to show its permission prompt again, without touching the running watcher.
    public func openSettingsAgain() {
        promptTask?.cancel()
        let provider = remoteProvider
        promptTask = Task { [weak self] in
            guard let remote = try? await provider() else { return }
            _ = await self?.requestPrompt(remote)
        }
    }

    public func cancel() {
        runTask?.cancel()
        promptTask?.cancel()
        runTask = nil
        promptTask = nil
        phase = .idle
        notifyChange()
    }

    // MARK: Flow

    private func launch(
        resetSteps: Bool,
        _ body: @escaping @MainActor (any ScreenHostRemoteTransporting) async throws -> Void
    ) {
        runTask?.cancel()
        if resetSteps { steps = [:] }
        phase = .running
        notifyChange()
        let provider = remoteProvider
        runTask = Task { [weak self] in
            do {
                let remote = try await provider()
                try Task.checkCancellation()
                try await body(remote)
            } catch is CancellationError {
                return
            } catch let failure as Failure {
                self?.fail(failure.message)
            } catch {
                self?.fail(error.localizedDescription)
            }
        }
    }

    private func runSetup(_ remote: any ScreenHostRemoteTransporting) async throws {
        if case .needsPermissions = requirement {
            setStep(.hook, .done)
            setStep(.app, .done)
            let status = try await fetchStatus(remote)
            try await settle(remote, status: status, prompt: true)
            return
        }
        var activeRemote = remote
        if requirement == .needsHookInstall || requirement == .needsHookUpdate {
            setStep(.hook, .active)
            try await installHook()
            try Task.checkCancellation()
            activeRemote = try await remoteProvider()
        }
        setStep(.hook, .done)
        try Task.checkCancellation()
        setStep(.app, .active)
        let status = try await ensureHost(activeRemote)
        setStep(.app, .done)
        try await settle(activeRemote, status: status, prompt: true)
    }

    private func ensureHost(_ remote: any ScreenHostRemoteTransporting) async throws -> HookScreenStatus {
        let command = requirement == .switchedOff
            ? ["screen", "enable", "--json"]
            : ["app", "ensure", "--enable", "--json"]
        let stdout = try await remote.runHookCommand(command, stdin: nil)
        switch HookScreenAnswer.parse(stdout: stdout) {
        case .noHook:
            throw Failure(message: L10n.Screen.reasonNoHook)
        case .oldHook:
            return try await fallbackEnsure(remote)
        case let .jsonData(data):
            let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if let code = json["error"] as? String {
                if Self.isUnsupportedCommand(code) {
                    return try await fallbackEnsure(remote)
                }
                throw Failure(message: HookAppInstallOutcome.errorMessage(for: code))
            }
            if let screen = json["screen"] as? [String: Any], let parsed = HookScreenStatus.parse(jsonObject: screen) {
                return parsed
            }
            if let parsed = HookScreenStatus.parse(jsonObject: json) {
                return parsed
            }
            return try await fetchStatus(remote)
        }
    }

    /// A remote Hook that predates `app ensure` / `screen enable`: install the app the old way, or explain.
    private func fallbackEnsure(_ remote: any ScreenHostRemoteTransporting) async throws -> HookScreenStatus {
        guard requirement != .switchedOff else {
            throw Failure(message: L10n.Screen.setupOldHook(hostName))
        }
        let stdout = try await remote.runHookCommand(["app", "install", "--json"], stdin: nil)
        let outcome = HookAppInstallOutcome.parse(stdout: stdout)
        guard outcome.ok else {
            throw Failure(message: outcome.message)
        }
        return try await fetchStatus(remote)
    }

    private static func isUnsupportedCommand(_ code: String) -> Bool {
        let lowered = code.lowercased()
        return lowered.contains("unknown") || lowered.contains("usage") || lowered.contains("unsupported")
    }

    private func settle(
        _ remote: any ScreenHostRemoteTransporting,
        status: HookScreenStatus,
        prompt: Bool
    ) async throws {
        if isReady(status) {
            complete()
            return
        }
        if status.desktop == "none" && status.installed {
            throw Failure(message: L10n.Screen.setupNoDesktop)
        }
        if needsPermission(status) {
            setStep(.permission, .active)
            phase = .waitingForPermission
            notifyChange()
            if prompt, let failure = await requestPrompt(remote) {
                throw failure
            }
        }
        try await watch(remote)
    }

    private func watch(_ remote: any ScreenHostRemoteTransporting) async throws {
        let limit = max(1, Int(watchWindow / watchInterval))
        var ticks = 0
        while ticks < limit {
            try await clock.sleep(for: watchInterval)
            guard isForeground else { continue }
            ticks += 1
            guard let status = try? await fetchStatus(remote) else { continue }
            if isReady(status) {
                complete()
                return
            }
            if needsPermission(status), stepState(.permission) != .active {
                setStep(.permission, .active)
                phase = .waitingForPermission
                notifyChange()
            }
        }
        phase = .timedOut
        notifyChange()
    }

    /// Runs `screen prompt-permissions`; a failure only when the computer says why it cannot (locked, no desktop).
    private func requestPrompt(_ remote: any ScreenHostRemoteTransporting) async -> Failure? {
        guard let stdout = try? await remote.runHookCommand(["screen", "prompt-permissions", "--json"], stdin: nil),
              case let .jsonData(data) = HookScreenAnswer.parse(stdout: stdout),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (json["ok"] as? Bool) == false else {
            return nil
        }
        switch json["reason"] as? String {
        case "locked": return Failure(message: L10n.Screen.setupLocked)
        case "no-desktop": return Failure(message: L10n.Screen.setupNoDesktop)
        default: return nil
        }
    }

    private func fetchStatus(_ remote: any ScreenHostRemoteTransporting) async throws -> HookScreenStatus {
        let stdout = try await remote.runHookCommand(["screen", "status", "--json"], stdin: nil)
        guard let status = HookScreenStatus.parse(stdout: stdout) else {
            throw Failure(message: L10n.Screen.reasonDefault)
        }
        return status
    }

    private func needsPermission(_ status: HookScreenStatus) -> Bool {
        showsPermissionStep && resolvedPlatform != .windows && status.running && !status.screenPermission
    }

    private func isReady(_ status: HookScreenStatus) -> Bool {
        status.notReadyReason(platform: resolvedPlatform) == nil
            && status.installed && status.running && status.enabled
            && (resolvedPlatform == .windows || status.screenPermission)
    }

    private func complete() {
        for step in ScreenOnboardingStep.allCases { steps[step] = .done }
        phase = .connected
        notifyChange()
        onReady()
    }

    private func fail(_ message: String) {
        for (step, state) in steps where state == .active { steps[step] = .pending }
        phase = .failed(message)
        notifyChange()
    }

    private func setStep(_ step: ScreenOnboardingStep, _ state: ScreenOnboardingStepState) {
        steps[step] = state
        notifyChange()
    }

    private func notifyChange() {
        onChange?()
    }
}
