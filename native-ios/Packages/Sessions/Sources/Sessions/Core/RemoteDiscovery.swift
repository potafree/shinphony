import ShinL10n
import ShinModels
import Foundation

public struct RemoteSessionDiscoveryResult: Sendable {
    public var sessions: [RemoteSessionTarget]
    public var availableManagers: Set<RemoteSessionManager>
    public var failures: [RemoteSessionManager: RemoteProviderFailure]

    public init(
        sessions: [RemoteSessionTarget] = [],
        availableManagers: Set<RemoteSessionManager> = [],
        failures: [RemoteSessionManager: RemoteProviderFailure] = [:]
    ) {
        self.sessions = sessions
        self.availableManagers = availableManagers
        self.failures = failures
    }
}

public enum RemoteSessionDiscovery {
    public static let loginPathPreamble =
        "PATH=\"${PATH:-/usr/bin:/bin}:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin\"; export PATH; "

    static let availableMarker = "__SHINPHONY_AVAILABLE__"
    static let fieldMarker = "__SHINPHONY_FIELD__"
    public static let hookSessionsHeader = "__SHINPHONY_HOOK_SESSIONS_V1__"

    static let managerMarkers: [(RemoteSessionManager, String)] = [
        (.tmux, "__SHINPHONY_REMOTE_TMUX__"),
        (.zellij, "__SHINPHONY_REMOTE_ZELLIJ__"),
        (.screen, "__SHINPHONY_REMOTE_SCREEN__"),
        (.byobu, "__SHINPHONY_REMOTE_BYOBU__"),
    ]

    public static func hookFirstCommand(hookBinary: String?) -> String {
        guard let hookBinary, matchesPattern(hookBinary, "^[a-f0-9]{64}$") else {
            return posixCommand
        }
        let root = "$HOME/.shinphony-agent"
        let current = "\(root)/shinphony-hook-\(hookBinary)"
        let legacy = "\(root)/agent-\(hookBinary)"
        let hook =
            "\"$(if test -x \"\(current)\"; then printf %s \"\(current)\"; "
            + "else printf %s \"\(legacy)\"; fi)\" sessions"
        return "shinphony_sessions=$(\(hook) 2>/dev/null) && "
            + "case \"$shinphony_sessions\" in \(hookSessionsHeader)*) "
            + "printf '%s\\n' \"$shinphony_sessions\"; exit 0;; esac\n"
            + posixCommand
    }

    public static let posixCommand = loginPathPreamble + """
    LC_ALL=C; export LC_ALL
    printf '__SHINPHONY_REMOTE_TMUX__\\n'
    if command -v tmux >/dev/null 2>&1; then
      printf '__SHINPHONY_AVAILABLE__\\n'
      tmux list-sessions -F '#{session_name}\(fieldMarker)#{session_attached}\(fieldMarker)#{session_windows}\(fieldMarker)#{session_id}\(fieldMarker)#{pid}\(fieldMarker)#{session_created}\(fieldMarker)#{pane_current_path}' 2>/dev/null || true
    fi
    printf '__SHINPHONY_REMOTE_ZELLIJ__\\n'
    if command -v zellij >/dev/null 2>&1; then
      printf '__SHINPHONY_AVAILABLE__\\n'
      zellij list-sessions 2>/dev/null || true
    fi
    printf '__SHINPHONY_REMOTE_SCREEN__\\n'
    if command -v screen >/dev/null 2>&1; then
      printf '__SHINPHONY_AVAILABLE__\\n'
      screen -ls 2>/dev/null || true
    fi
    printf '__SHINPHONY_REMOTE_BYOBU__\\n'
    if command -v byobu >/dev/null 2>&1; then
      printf '__SHINPHONY_AVAILABLE__\\n'
      byobu list-sessions -F '#{session_name}\(fieldMarker)#{session_attached}\(fieldMarker)#{session_windows}\(fieldMarker)#{session_id}\(fieldMarker)#{pid}\(fieldMarker)#{session_created}\(fieldMarker)#{pane_current_path}' 2>/dev/null || true
    fi
    """

    public static func collect(
        capabilities: RemoteShellCapabilities,
        loadLegacy: @escaping () async throws -> String,
        loadHc: @escaping (Bool) async throws -> [RemoteSessionTarget],
        loadRex: ((Bool) async throws -> [RemoteSessionTarget])? = nil
    ) async -> RemoteSessionDiscoveryResult {
        @Sendable func failure(_ error: Error) -> RemoteProviderFailure {
            if let provider = error as? RemoteProviderException {
                return provider.failure
            }
            if error is RemoteProbeTimeout {
                return RemoteProviderFailure(
                    .timeout, L10n.Logic.detectionTimedOut)
            }
            return RemoteProviderFailure(
                .unsupported,
                L10n.Logic.detectionFailed)
        }

        async let legacyRun: (result: RemoteSessionDiscoveryResult, failure: RemoteProviderFailure?) = {
            guard capabilities.supportsPosix else {
                return (RemoteSessionDiscoveryResult(), nil)
            }
            do {
                return (parse(try await loadLegacy()), nil)
            } catch {
                return (RemoteSessionDiscoveryResult(), failure(error))
            }
        }()
        async let hcRun: (targets: [RemoteSessionTarget], failure: RemoteProviderFailure?) = {
            do {
                return (try await loadHc(capabilities.usesPowerShell), nil)
            } catch {
                return ([], failure(error))
            }
        }()
        async let rexRun: (targets: [RemoteSessionTarget], failure: RemoteProviderFailure?) = {
            guard let loadRex,
                  capabilities.supportsPosix || capabilities.nativeWindows
            else { return ([], nil) }
            do {
                return (try await loadRex(capabilities.nativeWindows), nil)
            } catch {
                return ([], failure(error))
            }
        }()

        let legacy = await legacyRun
        let hc = await hcRun
        let rex = await rexRun
        var failures = legacy.result.failures
        if let legacyFailure = legacy.failure {
            for manager in [RemoteSessionManager.tmux, .zellij, .screen, .byobu] {
                failures[manager] = legacyFailure
            }
        }
        if let hcFailure = hc.failure {
            failures[.hc] = hcFailure
        }
        if let rexFailure = rex.failure {
            failures[.rex] = rexFailure
        }
        var available = legacy.result.availableManagers
        if hc.failure == nil { available.insert(.hc) }
        if loadRex != nil,
           capabilities.supportsPosix || capabilities.nativeWindows,
           rex.failure == nil {
            available.insert(.rex)
        }
        return RemoteSessionDiscoveryResult(
            sessions: legacy.result.sessions + hc.targets + rex.targets,
            availableManagers: available,
            failures: failures)
    }

    public static func parse(_ output: String) -> RemoteSessionDiscoveryResult {
        var sessions: [RemoteSessionTarget] = []
        var availableManagers: Set<RemoteSessionManager> = []
        var currentManager: RemoteSessionManager?
        for rawLine in output.replacingOccurrences(of: "\r", with: "").components(separatedBy: "\n") {
            let line = stripAnsi(rawLine).trimmingCharacters(in: .whitespaces)
            if let marked = managerMarkers.first(where: { $0.1 == line }) {
                currentManager = marked.0
                continue
            }
            guard let manager = currentManager, !line.isEmpty else { continue }
            if line == availableMarker {
                availableManagers.insert(manager)
                continue
            }
            guard let target = parseLine(manager, line),
                  target.isValid,
                  !sessions.contains(where: { $0.identity == target.identity })
            else { continue }
            sessions.append(target)
        }
        let order = RemoteSessionManager.allCases
        sessions.sort {
            let left = order.firstIndex(of: $0.manager) ?? order.count
            let right = order.firstIndex(of: $1.manager) ?? order.count
            if left != right { return left < right }
            return $0.name.lowercased() < $1.name.lowercased()
        }
        return RemoteSessionDiscoveryResult(
            sessions: sessions, availableManagers: availableManagers)
    }

    static func parseLine(_ manager: RemoteSessionManager, _ line: String) -> RemoteSessionTarget? {
        switch manager {
        case .hc, .rex:
            return nil
        case .tmux:
            return parseTmuxStyleLine(manager, line)
        case .byobu:
            return parseTmuxStyleLine(manager, line) ?? parseScreenLine(line, manager: manager)
        case .zellij:
            return parseZellijLine(line)
        case .screen:
            return parseScreenLine(line)
        }
    }

    static func parseTmuxStyleLine(
        _ manager: RemoteSessionManager, _ line: String
    ) -> RemoteSessionTarget? {
        let fields = line.components(separatedBy: fieldMarker)
        guard fields.count == 3 || fields.count >= 6 else { return nil }
        let attachedClients = Int(fields[1].trimmingCharacters(in: .whitespaces)) ?? 0
        return RemoteSessionTarget(
            manager: manager,
            name: fields[0].trimmingCharacters(in: .whitespaces),
            isAttached: attachedClients > 0,
            windowCount: Int(fields[2].trimmingCharacters(in: .whitespaces)),
            sessionId: fields.count >= 6
                && matchesPattern(fields[3], "^\\$[0-9]+$") ? fields[3] : nil,
            serverPid: fields.count >= 6 ? Int(fields[4]) : nil,
            sessionCreated: fields.count >= 6 ? Int(fields[5]) : nil,
            directory: fields.count >= 7
                ? HcProvider.safePath(fields[6...].joined(separator: fieldMarker)) : nil)
    }

    static func parseZellijLine(_ line: String) -> RemoteSessionTarget? {
        let upper = line.uppercased()
        if upper.contains("EXITED") || upper.hasPrefix("NO ACTIVE")
            || upper.hasPrefix("NO SESSION") {
            return nil
        }
        let name = line.components(separatedBy: .whitespaces).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return RemoteSessionTarget(
            manager: .zellij, name: name,
            isAttached: upper.contains("CURRENT") || upper.contains("ATTACHED") ? true : nil)
    }

    static func parseScreenLine(
        _ line: String, manager: RemoteSessionManager = .screen
    ) -> RemoteSessionTarget? {
        guard let regex = try? NSRegularExpression(
            pattern: "^\\s*\\d+\\.([^\\s(]+)\\s+\\((Attached|Detached)",
            options: [.caseInsensitive]),
            let match = regex.firstMatch(
                in: line, range: NSRange(line.startIndex..., in: line)),
            let nameRange = Range(match.range(at: 1), in: line),
            let attachedRange = Range(match.range(at: 2), in: line)
        else { return nil }
        return RemoteSessionTarget(
            manager: manager,
            name: String(line[nameRange]),
            isAttached: String(line[attachedRange]).lowercased() == "attached")
    }

    static func stripAnsi(_ value: String) -> String {
        let pattern = "\u{1b}(?:\\[[0-?]*[ -/]*[@-~]|\\][^\u{7}]*(?:\u{7}|\u{1b}\\\\))"
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return value }
        return regex.stringByReplacingMatches(
            in: value, range: NSRange(value.startIndex..., in: value), withTemplate: "")
    }
}
