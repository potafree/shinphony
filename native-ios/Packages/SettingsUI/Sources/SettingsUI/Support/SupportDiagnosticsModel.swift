import Foundation
import ShinTrace

public enum DiagnosticArea: String, CaseIterable, Sendable {
    case ssh, forwarding, http, webView, preview, screenshot, localStorage
}

public enum DiagnosticState: String, CaseIterable, Sendable {
    case connected, disconnected, failed, cancelled, invalidInput, unavailable
}

public enum SshDiagnosticRole: String, CaseIterable, Sendable {
    case target, jump
}

public enum SshDiagnosticStage: String, CaseIterable, Sendable {
    case started, reading, readAllowed, readCancelled, readUnavailable
    case authenticating, authenticated, rejected, interrupted, hostKeyChanged, hostKeyUntrusted
}

public enum PairingDiagnostic: String, CaseIterable, Sendable {
    case untrustedHelper, unverifiedRelease, expiredRelease, unsupportedPlatform, noSecureEnclave
}

public enum HookDiagnostic: String, CaseIterable, Sendable {
    case noRegistry = "no-registry"
    case discovered
    case statusFailed = "status-failed"
    case current
    case updating
    case updated
    case updateFailed = "update-failed"

    public var code: String { rawValue }
}

public enum LiveActivityDiagnostic: String, CaseIterable, Sendable {
    case restoreNoRecord = "restore-no-record"
    case restoreHostGone = "restore-host-gone"
    case restoreStatusFailed = "restore-status-failed"
    case restoreUnavailable = "restore-unavailable"
    case restoreShowing = "restore-showing"
    case restoreSameBuild = "restore-same-build"
    case restored = "restored"
    case restoreFailed = "restore-failed"
    case relayCleared = "relay-cleared"
    case relayClearFailed = "relay-clear-failed"

    public var code: String { rawValue }
}

/// Allowlisted, memory-only support facts. No API accepts arbitrary text,
/// exceptions, URLs, host identities, command output or credentials.
@MainActor
public final class SupportDiagnostics {
    public static let limit = 12
    public static let format = "shinphony-support-v1"

    public let platform: String
    public let buildMode: String

    private var events: [(area: DiagnosticArea, state: DiagnosticState)] = []
    private var ssh: [(attempt: Int, stage: SshDiagnosticStage, role: SshDiagnosticRole)] = []
    private var pairings: [PairingDiagnostic] = []
    private var hooks: [HookDiagnostic] = []
    private var liveActivity: [LiveActivityDiagnostic] = []
    private var migrationAudit: [String: Any]?
    private var nextSshAttempt = 0

    public init(platform: String = "ios", buildMode: String = SupportDiagnostics.defaultBuildMode) {
        self.platform = platform
        self.buildMode = buildMode
    }

    public static var defaultBuildMode: String {
        #if DEBUG
        return "debug"
        #else
        return "release"
        #endif
    }

    /// The launch migration read (data_migration.md §5.7): only the allowlisted
    /// `shinphony.migration-audit.v1` schema and each category's status/count, never stored content.
    public func recordMigrationDiagnostic(_ jsonString: String) {
        guard let data = jsonString.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["schema"] as? String == "shinphony.migration-audit.v1",
              let entries = object["entries"] as? [[String: Any]]
        else { return }
        let clean: [[String: Any]] = entries.compactMap { entry in
            guard let category = entry["category"] as? String,
                  let status = entry["status"] as? String,
                  let count = entry["count"] as? Int
            else { return nil }
            return ["category": category, "status": status, "count": count]
        }
        migrationAudit = ["schema": "shinphony.migration-audit.v1", "entries": clean]
    }

    public func record(_ area: DiagnosticArea, _ state: DiagnosticState) {
        events.append((area: area, state: state))
        if events.count > Self.limit { events.removeFirst(events.count - Self.limit) }
    }

    public func beginSshAttempt() -> Int {
        nextSshAttempt += 1
        return nextSshAttempt
    }

    public func recordSsh(_ attempt: Int, stage: SshDiagnosticStage, role: SshDiagnosticRole) {
        ssh.append((attempt: attempt, stage: stage, role: role))
        if ssh.count > Self.limit { ssh.removeFirst(ssh.count - Self.limit) }
    }

    public func recordPairing(_ diagnostic: PairingDiagnostic) {
        pairings.append(diagnostic)
        if pairings.count > Self.limit { pairings.removeFirst(pairings.count - Self.limit) }
    }

    public func recordHook(_ diagnostic: HookDiagnostic) {
        hooks.append(diagnostic)
        if hooks.count > Self.limit { hooks.removeFirst(hooks.count - Self.limit) }
    }

    public func recordLiveActivity(_ diagnostic: LiveActivityDiagnostic) {
        liveActivity.append(diagnostic)
        if liveActivity.count > Self.limit {
            liveActivity.removeFirst(liveActivity.count - Self.limit)
        }
    }

    public func clear() {
        events.removeAll()
        ssh.removeAll()
        pairings.removeAll()
        hooks.removeAll()
        liveActivity.removeAll()
    }

    public func summary(trace: TapTrace? = nil, window: TapTraceWindow = .recent) -> String {
        var object: [String: Any] = [
            "format": Self.format,
            "platform": platform,
            "buildMode": buildMode,
            "sshAttempts": ssh.map { entry -> [String: Any] in
                ["attempt": entry.attempt, "stage": entry.stage.rawValue, "role": entry.role.rawValue]
            },
            "events": events.map { entry -> [String: Any] in
                ["area": entry.area.rawValue, "state": entry.state.rawValue]
            },
            "pairingFailures": pairings.map(\.rawValue),
            "hookChecks": hooks.map(\.code),
            "liveActivity": liveActivity.map(\.code),
        ]
        if let migrationAudit {
            object["migrationAudit"] = migrationAudit
        }
        if let trace {
            let records = window.records(in: trace)
            let taps = records.filter { $0.step == .tap }.count
            object["trace"] = [
                "window": window.label,
                "steps": records.count,
                "taps": taps,
                "failures": trace.failures,
            ]
        }
        let data = (try? JSONSerialization.data(
            withJSONObject: object, options: [.prettyPrinted, .sortedKeys]))
            ?? Data("{}".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
