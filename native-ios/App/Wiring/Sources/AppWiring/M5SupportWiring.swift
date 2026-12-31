import Foundation
import SettingsUI
import ShinAuth
import ShinKit
import ShinModels
import ShinTrace

/// Support diagnostics + TapTrace share the app's one trace and diagnostics instance, so the page reports what the
/// app actually recorded rather than an empty second store.
@MainActor public struct M5SupportWiring {
    public let diagnostics: SupportDiagnostics
    public let trace: TapTrace

    public init(diagnostics: SupportDiagnostics, trace: TapTrace) {
        self.diagnostics = diagnostics
        self.trace = trace
    }

    public func record(_ area: DiagnosticArea, _ state: DiagnosticState) {
        diagnostics.record(area, state)
    }

    public func summary(window: TapTraceWindow = .recent) -> String {
        diagnostics.summary(trace: trace, window: window)
    }

    public func exportTrace(window: TapTraceWindow = .recent) throws -> String {
        try TraceExporter.text(trace: trace, window: window)
    }
}

/// The app's Face ID window answers for Server info's silent poll gate: silent polling never prompts.
@MainActor public final class M5BiometricStatusGate: BiometricStatusGate {
    private let gate: BiometricGate

    public init(gate: BiometricGate) {
        self.gate = gate
    }

    public func hardwareUnlockWindowOpen() async -> Bool {
        await gate.hasOpenWindow()
    }

    public func biometricEnabled() async -> Bool {
        await gate.currentSettings().enabled
    }

    public func biometricWindowOpen() async -> Bool {
        await gate.hasOpenWindow()
    }
}

/// Runs the marked host metrics command over the app's ensured connection and parses the allowlisted sections.
@MainActor public final class M5ServerStatusCollector: ServerStatusCollecting {
    public typealias Run = @MainActor (ServerInfoTarget, Bool) async throws -> String
    private let run: Run

    public init(run: @escaping Run) {
        self.run = run
    }

    public func collectStatus(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HardwareStatusSnapshot {
        let output: String
        do {
            output = try await run(target, allowAuthorization)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ServerStatusError.network
        }
        guard HardwareStatusSnapshot.hasStatusMarkers(output) else { throw ServerStatusError.other }
        return HardwareStatusSnapshot.parse(output, checkedAt: Date())
    }
}

/// The Server info panel (NR-77): target row, collector and Face ID gate from the app's stores.
public enum M5ServerInfoWiring {
    public static func target(for server: ServerProfile) -> ServerInfoTarget {
        let targetKeyKind = keyKind(for: server.identityKeyId, auth: server.authMethod)
        let jumpKeyKind = keyKind(for: server.jumpChain.last?.effectiveIdentityKeyId(destination: server),
                                  auth: server.jumpChain.last?.authMethod ?? server.authMethod)
        return ServerInfoTarget(
            id: server.id, name: server.name, address: "\(server.username)@\(server.host)",
            keyKind: targetKeyKind, jumpKeyKind: jumpKeyKind)
    }

    private static func keyKind(for keyID: String?, auth: AuthMethod) -> ServerInfoKeyKind {
        guard auth == .sshKey, let keyID, !keyID.isEmpty else { return .none }
        return DeviceKeyID(keyID) != nil ? .hardware : .imported
    }

    @MainActor public static func model(
        server: ServerProfile, collector: any ServerStatusCollecting,
        gate: any BiometricStatusGate = ClosedBiometricStatusGate()
    ) -> ServerInfoModel {
        ServerInfoModel(target: target(for: server), collector: collector, gate: gate)
    }
}

/// Host Monitor (#884 PR 2A): one marked probe per tick over the host's pooled `ChainConnection` (tool
/// `host-monitor`; an exec channel, so 0 interactive PTYs and 0 shell-history entries). A host whose platform is
/// known runs only its own probe. An unknown host runs the POSIX probe first and, only when the reply has no
/// `__SHINMON_V1__` marker, the PowerShell probe; the platform that answered is remembered so later ticks send one
/// command.
@MainActor public final class M5HostMonitorCollector: HostMonitorCollecting {
    public typealias Run = @MainActor (_ command: String, _ allowAuthorization: Bool) async throws -> String
    public typealias Platform = @MainActor () async -> M5RemoteShellPlatform?
    public typealias Now = @MainActor () -> Double

    public private(set) var detectedPlatform: M5RemoteShellPlatform?
    private let platform: Platform
    private let now: Now
    private let onDetected: (@MainActor (HostMonitorPlatform) async -> Void)?
    private let run: Run

    public init(
        platform: @escaping Platform = { nil }, now: @escaping Now = M5HostMonitorCollector.uptimeNow,
        onDetected: (@MainActor (HostMonitorPlatform) async -> Void)? = nil, run: @escaping Run
    ) {
        self.platform = platform
        self.now = now
        self.onDetected = onDetected
        self.run = run
    }

    /// The device's monotonic clock: the Δt fallback for hosts without one (macOS).
    public static func uptimeNow() -> Double {
        ProcessInfo.processInfo.systemUptime
    }

    public func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
        let known: M5RemoteShellPlatform?
        if let detectedPlatform {
            known = detectedPlatform
        } else {
            known = await platform()
        }
        let order: [M5RemoteShellPlatform] = known == .windows ? [.windows, .posix] : [.posix, .windows]
        for candidate in order {
            let command = candidate == .windows ? HostMonitorProbe.windowsCommand : HostMonitorProbe.posixCommand
            let output: String
            do {
                output = try await run(command, allowAuthorization)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                throw ServerStatusError.network
            }
            try Task.checkCancellation()
            if let sample = HostMonitorParser.parse(output, receivedAt: now()) {
                detectedPlatform = candidate
                await onDetected?(sample.platform)
                return sample
            }
        }
        throw ServerStatusError.other
    }
}

/// Builds Host Monitor pollers for the app and maps the app lifecycle onto them (NR05: the app's
/// `LifecyclePhaseSource`, never `UIApplication.applicationState`).
public enum M5HostMonitorWiring {
    public static let tool = "host-monitor"

    public static func phase(_ phase: LifecyclePhase) -> HostMonitorLifecyclePhase {
        switch phase {
        case .active: return .active
        case .inactive: return .inactive
        case .background: return .background
        }
    }

    @MainActor public static func poller(
        server: ServerProfile, collector: any HostMonitorCollecting,
        clock: any HostMonitorClock = HostMonitorContinuousClock(), timing: HostMonitorTiming = .standard
    ) -> HostMonitorPoller {
        HostMonitorPoller(target: M5ServerInfoWiring.target(for: server), collector: collector, clock: clock, timing: timing)
    }

    /// Feeds every lifecycle change to the poller until the returned task is cancelled (the sheet's lifetime). The
    /// poller is held weakly, so a dismissed sheet's poller is not kept alive by this binding.
    @MainActor public static func bindLifecycle(
        _ poller: HostMonitorPoller, source: any LifecyclePhaseSource
    ) -> Task<Void, Never> {
        Task { @MainActor [weak poller] in
            for await phase in source.phases() {
                guard let poller, !Task.isCancelled else { return }
                poller.setLifecycle(Self.phase(phase))
            }
        }
    }
}
