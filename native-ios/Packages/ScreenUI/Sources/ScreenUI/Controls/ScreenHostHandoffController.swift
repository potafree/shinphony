import Foundation
import Security
import ShinKit
import ShinL10n
import ShinphonyRemoteScreen

/// Single-use Engine C handoff token (`64` lowercase hex) + nonce (`16` lowercase hex), handed to Hook over
/// `screen arm --json` stdin (never on a command line) and echoed in the loopback `Hello`.
public struct ScreenHostHandoffTicket: Sendable, Equatable, CustomStringConvertible {
    public static let defaultLoopbackPorts: [Int] = Array(47310...47319)

    public let token: String
    public let nonce: String

    public init?(token: String, nonce: String) {
        guard Self.isLowercaseHex(token, count: 64),
              Self.isLowercaseHex(nonce, count: 16) else {
            return nil
        }
        self.token = token
        self.nonce = nonce
    }

    public static func generate(randomBytes: ((Int) -> [UInt8])? = nil) -> ScreenHostHandoffTicket {
        let makeBytes: (Int) -> [UInt8] = randomBytes ?? { count in
            var buffer = [UInt8](repeating: 0, count: count)
            let status = SecRandomCopyBytes(kSecRandomDefault, count, &buffer)
            if status != errSecSuccess {
                var rng = SystemRandomNumberGenerator()
                for idx in 0..<count {
                    buffer[idx] = UInt8.random(in: 0...255, using: &rng)
                }
            }
            return buffer
        }
        let tokenHex = makeBytes(32).map { String(format: "%02x", $0) }.joined()
        let nonceHex = makeBytes(8).map { String(format: "%02x", $0) }.joined()
        return ScreenHostHandoffTicket(uncheckedToken: tokenHex, uncheckedNonce: nonceHex)
    }

    init(uncheckedToken: String, uncheckedNonce: String) {
        self.token = uncheckedToken
        self.nonce = uncheckedNonce
    }

    public func armStdinJSON() -> String {
        #"{"v":1,"token":"\#(token)","nonce":"\#(nonce)"}"#
    }

    public var description: String {
        "ScreenHostHandoffTicket(<redacted>)"
    }

    private static func isLowercaseHex(_ text: String, count: Int) -> Bool {
        text.utf8.count == count && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

/// Parsed answer from running the remote computer's Hook CLI.
public enum HookScreenAnswer: Sendable, Equatable {
    case noHook
    case oldHook
    case jsonData(Data)

    public static func parse(stdout: String) -> HookScreenAnswer {
        for rawLine in stdout.split(whereSeparator: \.isNewline).reversed() {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{"),
                  let data = trimmed.data(using: .utf8),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                continue
            }
            if (object["hook"] as? String) == "none" {
                return .noHook
            }
            return .jsonData(data)
        }
        return .oldHook
    }
}

/// Parsed `shinphony-hook screen status --json` payload.
public struct HookScreenStatus: Sendable, Equatable {
    public let installed: Bool
    public let running: Bool
    public let enabled: Bool
    public let screenPermission: Bool
    public let inputPermission: Bool
    public let desktop: String
    public let ports: [Int]

    public init(
        installed: Bool,
        running: Bool,
        enabled: Bool,
        screenPermission: Bool,
        inputPermission: Bool,
        desktop: String,
        ports: [Int]
    ) {
        self.installed = installed
        self.running = running
        self.enabled = enabled
        self.screenPermission = screenPermission
        self.inputPermission = inputPermission
        self.desktop = desktop
        self.ports = ports
    }

    public static func parse(stdout: String) -> HookScreenStatus? {
        guard case let .jsonData(data) = HookScreenAnswer.parse(stdout: stdout),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return parse(jsonObject: json)
    }

    static func parse(jsonObject json: [String: Any]) -> HookScreenStatus? {
        guard (json["v"] as? Int) == 1 else { return nil }
        let perms = (json["permissions"] as? [String: Any]) ?? [:]
        let rawPorts = (json["ports"] as? [Any]) ?? []
        let validPorts = rawPorts.compactMap { item -> Int? in
            guard let port = item as? Int, port > 0, port < 65_536 else { return nil }
            return port
        }
        return HookScreenStatus(
            installed: (json["installed"] as? Bool) == true,
            running: (json["running"] as? Bool) == true,
            enabled: (json["enabled"] as? Bool) == true,
            screenPermission: (perms["screen"] as? Bool) == true,
            inputPermission: (perms["input"] as? Bool) == true,
            desktop: (json["desktop"] as? String) ?? "none",
            ports: validPorts
        )
    }

    public func notReadyReason(platform: ScreenHostPlatform) -> String? {
        if desktop == "none" && platform == .linux {
            return Self.reasonMessage("no-desktop", platform: platform)
        }
        if !installed {
            return Self.reasonMessage("not-installed", platform: platform)
        }
        if running && !enabled {
            return Self.reasonMessage("host-off", platform: platform)
        }
        if running && !screenPermission && platform != .windows {
            return Self.reasonMessage("permission-missing", platform: platform)
        }
        if desktop == "none" {
            return Self.reasonMessage("no-desktop", platform: platform)
        }
        return nil
    }

    /// The actionable gap behind `notReadyReason`, or `nil` when the host is ready or the gap is not fixable from the
    /// phone (no desktop session, locked screen).
    public func setupRequirement(platform: ScreenHostPlatform) -> ScreenSetupRequirement? {
        if desktop == "none" && platform == .linux { return nil }
        if !installed { return .needsAppInstall }
        if running && !enabled { return .switchedOff }
        if running && !screenPermission && platform != .windows { return .needsPermissions(platform) }
        return nil
    }

    public func orderedPorts(defaultPorts: [Int] = ScreenHostHandoffTicket.defaultLoopbackPorts) -> [Int] {
        let preferred = ports.filter { defaultPorts.contains($0) }
        let remainder = defaultPorts.filter { !preferred.contains($0) }
        return preferred + remainder
    }

    public static func reasonMessage(_ reason: String, platform: ScreenHostPlatform) -> String {
        switch reason {
        case "not-installed":
            L10n.Screen.reasonNotInstalled
        case "host-off":
            L10n.Screen.reasonHostOff
        case "permission-missing":
            switch platform {
            case .macOS:
                L10n.Screen.reasonPermissionMac
            case .linux:
                L10n.Screen.reasonPermissionLinux
            case .windows, .unknown:
                L10n.Screen.reasonPermissionOther
            }
        case "locked":
            L10n.Screen.reasonLocked
        case "no-desktop":
            platform == .linux
                ? L10n.Screen.reasonNoDesktopLinux
                : L10n.Screen.reasonNoDesktop
        case "timeout":
            L10n.Screen.reasonTimeout
        case "state-dir":
            L10n.Screen.reasonStateDir
        default:
            L10n.Screen.reasonDefault
        }
    }
}

/// High-level Hook App state shown on the Remote Screen status sheet.
public enum HookAppState: String, CaseIterable, Sendable, Equatable {
    case noHook
    case hookTooOld
    case notInstalled
    case updateAvailable
    case switchedOff
    case needsGrants
    case ready
    case unknown
}

/// Hook App status model driving `ScreenHostStatusViewController`.
public struct HookAppStatus: Sendable, Equatable {
    public let state: HookAppState
    public let version: String?
    public let availableVersion: String?
    public let screenStatus: HookScreenStatus?

    public init(
        state: HookAppState,
        version: String? = nil,
        availableVersion: String? = nil,
        screenStatus: HookScreenStatus? = nil
    ) {
        self.state = state
        self.version = version
        self.availableVersion = availableVersion
        self.screenStatus = screenStatus
    }

    public func shortLabel(platform: ScreenHostPlatform) -> String {
        switch state {
        case .noHook:
            L10n.Screen.appNeedsHook
        case .hookTooOld:
            L10n.Screen.appNeedsNewerHook
        case .notInstalled:
            L10n.Screen.appNotInstalled
        case .updateAvailable:
            L10n.Screen.appUpdateAvailable
        case .switchedOff:
            L10n.Screen.appSwitchedOff
        case .needsGrants:
            switch platform {
            case .macOS: L10n.Screen.appNeedsScreenRecordingMac
            case .linux: L10n.Screen.appNeedsPortal
            case .windows, .unknown: L10n.Screen.appNeedsPermission
            }
        case .ready:
            if let version, !version.isEmpty {
                L10n.Screen.appReadyVersion(version)
            } else {
                L10n.Screen.appReady
            }
        case .unknown:
            L10n.Screen.appNotChecked
        }
    }

    public func explanation(platform: ScreenHostPlatform) -> String {
        switch state {
        case .noHook:
            L10n.Screen.explainNoHook
        case .hookTooOld:
            L10n.Screen.explainHookTooOld
        case .notInstalled:
            L10n.Screen.explainNotInstalled
        case .updateAvailable:
            L10n.Screen.explainUpdate(version ?? L10n.Screen.olderRelease, availableVersion ?? L10n.Screen.newerRelease)
        case .switchedOff:
            L10n.Screen.reasonHostOff
        case .needsGrants:
            switch platform {
            case .macOS:
                L10n.Screen.explainGrantsMac
            case .linux:
                L10n.Screen.explainGrantsLinux
            case .windows, .unknown:
                L10n.Screen.explainGrantsOther
            }
        case .ready:
            L10n.Screen.explainReady
        case .unknown:
            L10n.Screen.explainUnknown
        }
    }
}

/// Result of installing or updating the Hook App on the remote computer.
public struct HookAppInstallOutcome: Sendable, Equatable {
    public let ok: Bool
    public let message: String

    public init(ok: Bool, message: String) {
        self.ok = ok
        self.message = message
    }

    public static func parse(stdout: String) -> HookAppInstallOutcome {
        guard case let .jsonData(data) = HookScreenAnswer.parse(stdout: stdout),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return HookAppInstallOutcome(
                ok: false,
                message: L10n.Screen.installCannot
            )
        }
        let version = json["version"] as? String
        if (json["installed"] as? Bool) == true {
            let text = L10n.Screen.installInstalled(version ?? "")
                .replacingOccurrences(of: "  ", with: " ")
            return HookAppInstallOutcome(ok: true, message: text)
        }
        if (json["updated"] as? Bool) == true {
            return HookAppInstallOutcome(
                ok: true,
                message: L10n.Screen.installUpdated(version ?? L10n.Screen.latestRelease)
            )
        }
        if (json["updated"] as? Bool) == false {
            let suffix = (version?.isEmpty == false) ? " (\(version!))" : ""
            return HookAppInstallOutcome(
                ok: true,
                message: L10n.Screen.installUpToDate(suffix)
            )
        }
        let code = (json["error"] as? String) ?? ""
        return HookAppInstallOutcome(ok: false, message: errorMessage(for: code))
    }

    public static func errorMessage(for code: String) -> String {
        switch code {
        case "screen_session_active":
            L10n.Screen.errSessionActive
        case "hook_too_old":
            L10n.Screen.errHookTooOld
        case "update_check_failed":
            L10n.Screen.errCheckFailed
        case "update_busy":
            L10n.Screen.errBusy
        case "update_not_configured", "service_uninstalled":
            L10n.Screen.errNotConfigured
        case "app_release_missing":
            L10n.Screen.errReleaseMissing
        case "incompatible_release":
            L10n.Screen.errIncompatible
        case "app_installed":
            L10n.Screen.errAppInstalled
        case "app_not_installed":
            L10n.Screen.errAppNotInstalled
        case "state-dir":
            L10n.Screen.reasonStateDir
        default:
            L10n.Screen.errRolledBack(
                code.range(of: #"^[a-z0-9_-]{1,64}$"#, options: .regularExpression) == (code.startIndex..<code.endIndex)
                    ? " (\(code))" : ""
            )
        }
    }
}

/// Errors surfaced during `ScreenHostHandoffController` connection setup.
public struct ScreenHostHandoffError: LocalizedError, Sendable, Equatable {
    public let message: String
    /// Set when the failure is a host setup gap the phone can fix (see `ScreenOnboardingCoordinator`).
    public let setup: ScreenSetupRequirement?

    public init(_ message: String, setup: ScreenSetupRequirement? = nil) {
        self.message = message
        self.setup = setup
    }

    public var errorDescription: String? { message }
}

/// Remote SSH command + port-forward seam used by `ScreenHostHandoffController`.
public protocol ScreenHostRemoteTransporting: AnyObject, Sendable {
    func runHookCommand(_ args: [String], stdin: String?) async throws -> String
    func openLoopbackForward(port: Int) async throws -> any ScreenByteTransport
}

/// Buffers pre-auth Welcome/Accepted bytes read during loopback port probing and replays them once `ScreenSessionController` starts.
private final class ReplayableScreenByteTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let inner: any ScreenByteTransport
    private var bufferedChunks: [Data] = []
    private var closedReason: String?
    private var didClose = false
    private var downstreamReceive: (@Sendable (Data) -> Void)?
    private var downstreamClose: (@Sendable (String?) -> Void)?
    private var probeContinuation: CheckedContinuation<Bool, Never>?
    /// The probe's verdict once the first frame header (5 bytes, possibly split over many chunks) is read;
    /// kept so a verdict reached before the continuation is installed is not lost.
    private var probeDecision: Bool?
    private var headerBytes: [UInt8] = []
    private var totalReceived = 0
    /// `start(...)` is replaying buffered chunks: chunks arriving meanwhile (even re-entrantly from the
    /// downstream handler) queue behind them, so the session sees the stream in order.
    private var replaying = false

    init(_ inner: any ScreenByteTransport) {
        self.inner = inner
    }

    func probeHello(_ helloBytes: Data, timeoutNanoseconds: UInt64 = 1_500_000_000) async -> Bool {
        inner.start(
            onReceive: { [weak self] chunk in
                self?.handleIncoming(chunk)
            },
            onClose: { [weak self] reason in
                self?.handleClosed(reason)
            }
        )

        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { [weak self] in
                guard let self else { return false }
                return await withCheckedContinuation { continuation in
                    let immediate: Bool? = self.lock.withLock {
                        if let decided = self.probeDecision { return decided }
                        if self.didClose { return false }
                        self.probeContinuation = continuation
                        return nil
                    }
                    if let immediate {
                        continuation.resume(returning: immediate)
                    } else {
                        self.inner.send(helloBytes)
                    }
                }
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: timeoutNanoseconds)
                return false
            }
            let winner = await group.next() ?? false
            group.cancelAll()
            if !winner {
                self.finishProbe(false)
                self.inner.close()
            }
            return winner
        }
    }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock { replaying = true }
        while true {
            // Hand over the buffer in batches until it stays empty; only then go live, under the same lock, so
            // no chunk can overtake one still waiting to be replayed.
            let (replay, closedReason): ([Data], String??) = lock.withLock {
                if bufferedChunks.isEmpty {
                    replaying = false
                    if didClose { return ([], .some(self.closedReason)) }
                    downstreamReceive = onReceive
                    downstreamClose = onClose
                    return ([], nil)
                }
                let chunks = bufferedChunks
                bufferedChunks.removeAll()
                return (chunks, nil)
            }
            if replay.isEmpty {
                if let closedReason { onClose(closedReason) }
                return
            }
            for chunk in replay where !chunk.isEmpty {
                onReceive(chunk)
            }
        }
    }

    func send(_ data: Data) {
        inner.send(data)
    }

    func close() {
        finishProbe(false)
        lock.withLock {
            didClose = true
            downstreamReceive = nil
            downstreamClose = nil
            bufferedChunks.removeAll()
        }
        inner.close()
    }

    private func handleIncoming(_ chunk: Data) {
        guard !chunk.isEmpty else { return }
        var deliver: (@Sendable (Data) -> Void)?
        var verdict: Bool?

        lock.withLock {
            if let downstreamReceive, !replaying {
                deliver = downstreamReceive
            } else {
                bufferedChunks.append(chunk)
            }
            if probeDecision == nil {
                totalReceived += chunk.count
                if headerBytes.count < 5 {
                    let needed = 5 - headerBytes.count
                    headerBytes.append(contentsOf: chunk.prefix(needed))
                }
                if headerBytes.count == 5 {
                    let frameType = headerBytes[0]
                    let length = (Int(headerBytes[1]) << 24)
                        | (Int(headerBytes[2]) << 16)
                        | (Int(headerBytes[3]) << 8)
                        | Int(headerBytes[4])
                    if frameType == 0x86 {
                        verdict = true
                    } else if frameType != 0x80 || length > 64 * 1024 {
                        verdict = false
                    } else if totalReceived >= 5 + length {
                        verdict = true
                    }
                }
            }
        }

        if let verdict {
            finishProbe(verdict)
        }
        deliver?(chunk)
    }

    private func handleClosed(_ reason: String?) {
        var deliverClose: (@Sendable (String?) -> Void)?
        lock.withLock {
            didClose = true
            closedReason = reason
            // While replaying, `start` reports the close after the last buffered chunk.
            deliverClose = replaying ? nil : downstreamClose
        }
        finishProbe(false)
        deliverClose?(reason)
    }

    /// Records the verdict (first one wins) and wakes the probe if it is waiting.
    private func finishProbe(_ accepted: Bool) {
        let continuation: CheckedContinuation<Bool, Never>? = lock.withLock {
            if probeDecision == nil { probeDecision = accepted }
            let pending = probeContinuation
            probeContinuation = nil
            return pending
        }
        continuation?.resume(returning: accepted)
    }
}

/// `ContinuousClock`-backed `AppClock` for the port-scan retry when no test clock is injected.
private struct ScreenHandoffSystemClock: AppClock {
    private let origin = ContinuousClock.now
    var uptime: Duration { origin.duration(to: ContinuousClock.now) }
    var wallTime: Date { Date() }
    func sleep(for duration: Duration) async throws { try await Task.sleep(for: duration) }
}

/// Orchestrates Hook `screen status` / `screen arm` and loopback port discovery. Every platform goes through
/// Hook over SSH: a missing or old Hook is an error with setup copy, never a desktop-app URL fallback (D6).
public final class ScreenHostHandoffController: Sendable {
    public let platform: ScreenHostPlatform
    public let candidatePorts: [Int]
    /// A cold-launched Hook App opens its port a moment after `screen arm` acks: the port range is scanned
    /// again every `portScanRetryInterval` until `portScanWindow` has passed (Engine C handoff protocol).
    public let portScanRetryInterval: Duration
    public let portScanWindow: Duration
    private let clock: any AppClock

    public init(
        platform: ScreenHostPlatform,
        candidatePorts: [Int] = ScreenHostHandoffTicket.defaultLoopbackPorts,
        portScanRetryInterval: Duration = .milliseconds(500),
        portScanWindow: Duration = .seconds(15),
        clock: (any AppClock)? = nil
    ) {
        self.platform = platform
        self.candidatePorts = candidatePorts
        self.portScanRetryInterval = portScanRetryInterval
        self.portScanWindow = portScanWindow
        self.clock = clock ?? ScreenHandoffSystemClock()
    }

    public func loadAppStatus(using remote: any ScreenHostRemoteTransporting, statusOutput: String? = nil) async throws -> HookAppStatus {
        let appStdout: String
        if let statusOutput { appStdout = statusOutput }
        else { appStdout = try await remote.runHookCommand(["app", "status", "--json"], stdin: nil) }
        let appAnswer = HookScreenAnswer.parse(stdout: appStdout)
        switch appAnswer {
        case .noHook:
            return HookAppStatus(state: .noHook)
        case .oldHook:
            return HookAppStatus(state: .hookTooOld)
        case let .jsonData(data):
            guard let appJSON = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return HookAppStatus(state: .hookTooOld)
            }
            if let error = appJSON["error"] {
                guard let code = error as? String else { return HookAppStatus(state: .hookTooOld) }
                let normalized = code.lowercased()
                if code == "hook_too_old" || normalized.contains("unknown")
                    || normalized.contains("usage") || normalized.contains("unsupported") {
                    return HookAppStatus(state: .hookTooOld)
                }
                throw ScreenHostHandoffError(HookAppInstallOutcome.errorMessage(for: code))
            }
            guard (appJSON["installed"] as? Bool) == true else {
                return HookAppStatus(state: .notInstalled)
            }
            let version = appJSON["version"] as? String
            if let checkStdout = try? await remote.runHookCommand(["app", "check", "--json"], stdin: nil),
               case let .jsonData(checkData) = HookScreenAnswer.parse(stdout: checkStdout),
               let checkJSON = (try? JSONSerialization.jsonObject(with: checkData)) as? [String: Any],
               (checkJSON["updateAvailable"] as? Bool) == true {
                return HookAppStatus(
                    state: .updateAvailable,
                    version: version,
                    availableVersion: checkJSON["availableVersion"] as? String
                )
            }
            let screenStdout = (try? await remote.runHookCommand(["screen", "status", "--json"], stdin: nil)) ?? ""
            let screenStatus = HookScreenStatus.parse(stdout: screenStdout)
            if let screenStatus, screenStatus.running {
                if !screenStatus.enabled {
                    return HookAppStatus(state: .switchedOff, version: version, screenStatus: screenStatus)
                }
                if platform != .windows && !screenStatus.screenPermission {
                    return HookAppStatus(state: .needsGrants, version: version, screenStatus: screenStatus)
                }
            }
            return HookAppStatus(state: .ready, version: version, screenStatus: screenStatus)
        }
    }

    public func handoffAndDial(
        using remote: any ScreenHostRemoteTransporting,
        ticket: ScreenHostHandoffTicket = .generate(),
        maxWidth: Int = 0,
        maxHeight: Int = 0,
        statusOutput: String? = nil
    ) async throws -> (port: Int, endpoint: ScreenDialEndpoint) {
        var orderedPorts = candidatePorts

        let statusOut: String
        if let statusOutput { statusOut = statusOutput }
        else { statusOut = try await remote.runHookCommand(["screen", "status", "--json"], stdin: nil) }
        switch HookScreenAnswer.parse(stdout: statusOut) {
        case .noHook:
            throw ScreenHostHandoffError(L10n.Screen.reasonNoHook, setup: .needsHookInstall)
        case .oldHook:
            throw ScreenHostHandoffError(L10n.Screen.reasonOldHook, setup: .needsHookUpdate)
        case let .jsonData(data):
            if let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
               let parsed = HookScreenStatus.parse(jsonObject: json) {
                if let reason = parsed.notReadyReason(platform: platform) {
                    throw ScreenHostHandoffError(reason, setup: parsed.setupRequirement(platform: platform))
                }
                orderedPorts = parsed.orderedPorts(defaultPorts: candidatePorts)
            }
        }

        let armOut = try await remote.runHookCommand(["screen", "arm", "--json"], stdin: ticket.armStdinJSON())
        switch HookScreenAnswer.parse(stdout: armOut) {
        case let .jsonData(armData):
            let armJSON = ((try? JSONSerialization.jsonObject(with: armData)) as? [String: Any]) ?? [:]
            guard (armJSON["ok"] as? Bool) == true else {
                let code = (armJSON["reason"] as? String) ?? ""
                throw ScreenHostHandoffError(
                    HookScreenStatus.reasonMessage(code, platform: platform),
                    setup: ScreenSetupRequirement(reason: code, platform: platform)
                )
            }
        case .noHook:
            throw ScreenHostHandoffError(L10n.Screen.reasonNoHook, setup: .needsHookInstall)
        case .oldHook:
            throw ScreenHostHandoffError(L10n.Screen.reasonOldHook, setup: .needsHookUpdate)
        }

        let helloBytes = ScreenHostMessage.hello(
            version: ScreenHostMessage.version,
            token: ticket.token,
            maxWidth: UInt16(clamping: maxWidth),
            maxHeight: UInt16(clamping: maxHeight)
        ).encoded()

        // A cold-launched Hook App binds its port a moment after `screen arm` acks: scan the range again every
        // `portScanRetryInterval` until `portScanWindow` has passed.
        let scanStart = clock.uptime
        while true {
            for port in orderedPorts {
                guard let rawTransport = try? await remote.openLoopbackForward(port: port) else {
                    continue
                }
                let replay = ReplayableScreenByteTransport(rawTransport)
                if await replay.probeHello(helloBytes) {
                    let endpoint = ScreenDialEndpoint(
                        transport: replay,
                        token: ticket.token,
                        helloSent: true,
                        maxWidth: maxWidth,
                        maxHeight: maxHeight
                    )
                    return (port: port, endpoint: endpoint)
                }
            }
            try Task.checkCancellation()
            let elapsed = clock.uptime - scanStart
            guard elapsed < portScanWindow else { break }
            try await clock.sleep(for: min(portScanRetryInterval, portScanWindow - elapsed))
        }

        throw ScreenHostHandoffError(L10n.Screen.reasonTimeout)
    }
}
