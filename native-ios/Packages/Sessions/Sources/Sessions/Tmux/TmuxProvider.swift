import Foundation
import ShinL10n
import ShinModels

public enum TmuxProviderError: Error, Equatable, Sendable {
    case invalidRequest
    case invalidName
    case invalidSession
    case invalidOperation
    case invalidTarget
    case invalidHookIdentity
}

public struct TmuxCommandResult: Equatable, Sendable {
    public var exitCode: Int32
    public var stdout: String
    public var stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public typealias TmuxCommandRunner = @Sendable (String) async throws -> TmuxCommandResult

public struct TmuxWindow: Equatable, Sendable {
    public var sessionName: String
    public var index: Int
    public var name: String
    public var active: Bool
    public var paneCount: Int
    public var panes: [TmuxPane]

    public init(
        sessionName: String, index: Int, name: String, active: Bool,
        paneCount: Int, panes: [TmuxPane] = []
    ) {
        self.sessionName = sessionName
        self.index = index
        self.name = name
        self.active = active
        self.paneCount = paneCount
        self.panes = panes
    }

    public func withPanes(_ value: [TmuxPane]) -> TmuxWindow {
        TmuxWindow(
            sessionName: sessionName, index: index, name: name,
            active: active, paneCount: paneCount, panes: value)
    }
}

public struct TmuxPane: Equatable, Sendable {
    public var sessionName: String
    public var windowIndex: Int
    public var index: Int
    public var command: String?
    public var directory: String?
    public var active: Bool

    public init(
        sessionName: String, windowIndex: Int, index: Int,
        command: String? = nil, directory: String? = nil, active: Bool = false
    ) {
        self.sessionName = sessionName
        self.windowIndex = windowIndex
        self.index = index
        self.command = command
        self.directory = directory
        self.active = active
    }
}

public struct TmuxAttachTraceRecord: Equatable, Sendable {
    public var step: String
    public var reason: String
    public var outcome: String
    public var mux: String
    public var refusal: String?
    public var gone: Bool

    public init(
        step: String, reason: String, outcome: String, mux: String,
        refusal: String?, gone: Bool
    ) {
        self.step = step
        self.reason = reason
        self.outcome = outcome
        self.mux = mux
        self.refusal = refusal
        self.gone = gone
    }
}

/// tmux session listing, window listing, creation and attach commands.
/// Port of Dart `TmuxProvider` (lib/src/tmux_provider.dart).
public enum TmuxProvider {
    public static let fieldMarker = "__SHINPHONY_FIELD__"
    public static let treePanesMarker = "__SHINPHONY_PANES_V1__"
    public static let operationVariable = "SHINPHONY_CREATE_OPERATION"
    public static let windowOperationOption = "@shinphony_operation"
    public static let attachRefusedPrefix = "\u{1b}]9;shinphony-attach-refused="
    public static let attachGoneMarker = "\u{1b}]9;shinphony-attach-gone\u{7}"

    public static let pathPreamble = RemoteSessionDiscovery.loginPathPreamble

    public static let versionCommand = "\(pathPreamble)tmux -V"

    public static let listSessionsCommand = pathPreamble
        + "tmux list-sessions -F '#{session_name}\(fieldMarker)#{session_attached}"
        + "\(fieldMarker)#{session_windows}\(fieldMarker)#{session_id}"
        + "\(fieldMarker)#{pid}\(fieldMarker)#{session_created}"
        + "\(fieldMarker)#{pane_current_path}' 2>/dev/null"
    public static let listOperationsCommand = pathPreamble
        + "tmux list-sessions -F '#{session_name}\(fieldMarker)#{session_attached}"
        + "\(fieldMarker)#{session_windows}\(fieldMarker)#{session_id}"
        + "\(fieldMarker)#{pid}\(fieldMarker)#{session_created}"
        + "\(fieldMarker)#{pane_current_path}\(fieldMarker)#{SHINPHONY_CREATE_OPERATION}' 2>/dev/null"

    public static let listWindowOperationsCommand = pathPreamble
        + "tmux list-windows -a -F '#{session_name}\(fieldMarker)#{session_attached}"
        + "\(fieldMarker)#{session_windows}\(fieldMarker)#{session_id}"
        + "\(fieldMarker)#{pid}\(fieldMarker)#{session_created}"
        + "\(fieldMarker)#{pane_current_path}\(fieldMarker)#{@shinphony_operation}' 2>/dev/null"

    public static let listWindowsCommand = pathPreamble
        + "tmux list-windows -a -F '#{session_name}\(fieldMarker)#{window_index}"
        + "\(fieldMarker)#{window_name}\(fieldMarker)#{window_active}"
        + "\(fieldMarker)#{window_panes}' 2>/dev/null || true"

    public static let treeCommand = pathPreamble
        + "tmux list-windows -a -F '#{session_name}\(fieldMarker)#{window_index}"
        + "\(fieldMarker)#{window_name}\(fieldMarker)#{window_active}"
        + "\(fieldMarker)#{window_panes}' 2>/dev/null || true\n"
        + "printf '__SHINPHONY_PANES_V1__\\n'\n"
        + "tmux list-panes -a -F '#{session_name}\(fieldMarker)#{window_index}"
        + "\(fieldMarker)#{pane_index}\(fieldMarker)#{pane_current_command}"
        + "\(fieldMarker)#{pane_current_path}\(fieldMarker)#{pane_active}"
        + "\(fieldMarker)#{window_panes}' 2>/dev/null || true"

    public static func quote(_ value: String) -> String {
        "'\(value.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    public static func supportsCreate(_ version: String) -> Bool {
        let trimmed = version.trimmingCharacters(in: .whitespaces)
        guard let regex = try? NSRegularExpression(pattern: #"^tmux (\d+)\.(\d+)"#),
              let match = regex.firstMatch(
                in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              match.numberOfRanges == 3,
              let majorRange = Range(match.range(at: 1), in: trimmed),
              let minorRange = Range(match.range(at: 2), in: trimmed),
              let major = Int(trimmed[majorRange]),
              let minor = Int(trimmed[minorRange])
        else { return false }
        return major > 3 || (major == 3 && minor >= 2)
    }

    public static func sessionTarget(_ session: String) -> String {
        quote("\(matchesPattern(session, "^\\$[0-9]+$") ? session : "=\(session)"):")
    }

    public static func createCommand(_ request: RemoteSessionCreateRequest) throws -> String {
        guard request.isValid, request.manager == .tmux else {
            throw TmuxProviderError.invalidRequest
        }
        return try createSessionCommand(
            name: request.name, directory: request.directory,
            operationId: request.operationId)
    }

    public static func createSessionCommand(
        name: String, directory: String?, operationId: String?
    ) throws -> String {
        try validateName(name)
        if let directory { try validateDirectory(directory) }
        if let operationId { try validateOperation(operationId) }
        var command = "\(pathPreamble)tmux new-session -d -s \(quote(name))"
        if let operationId {
            command += " -e \(quote("\(operationVariable)=\(operationId)"))"
        }
        if let directory, !directory.isEmpty {
            command += " -c \(quote(directory))"
        }
        return command
    }

    public static func createWindowCommand(_ request: RemoteSessionCreateRequest) throws -> String {
        guard request.isValid, request.manager == .tmux, let session = request.inSession else {
            throw TmuxProviderError.invalidRequest
        }
        return try createWindowCommand(
            session: session, directory: request.directory,
            operationId: request.operationId)
    }

    public static func createWindowCommand(
        session: String, directory: String?, operationId: String?
    ) throws -> String {
        guard !session.isEmpty, session.utf16.count <= 256,
              !session.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
        else { throw TmuxProviderError.invalidSession }
        if let directory { try validateDirectory(directory) }
        if let operationId { try validateOperation(operationId) }
        var command = "\(pathPreamble)tmux new-window -t \(sessionTarget(session))"
        if let directory, !directory.isEmpty {
            command += " -c \(quote(directory))"
        }
        if let operationId {
            command += " \\; set-option -w \(windowOperationOption) \(quote(operationId))"
        }
        return command
    }

    public static func attachCommand(session: String) throws -> String {
        try validateName(session)
        let resolved = matchesPattern(session, "^\\$[0-9]+$") ? session : "=\(session)"
        return "\(pathPreamble)exec tmux -u -f ~/.shinphony/tmux.conf attach-session -t \(quote(resolved))"
    }

    public static func attachCommand(for target: RemoteSessionTarget) throws -> String {
        guard target.isValid else { throw TmuxProviderError.invalidTarget }
        let resolved = target.sessionId
            ?? target.name.trimmingCharacters(in: .whitespaces)
        return "\(pathPreamble)exec tmux -u -f ~/.shinphony/tmux.conf attach-session -t \(quote(resolved))"
    }

    public static var posixTmuxConfigCommand: String {
        let lines = [
            "set -g mouse on",
            "set -g history-limit 10000",
            "set -g allow-passthrough on",
            "bind -n WheelUpPane if -F '#{||:#{pane_in_mode},#{mouse_any_flag}}' "
                + "'send-keys -M' 'copy-mode -eH; send-keys -M'",
            "bind -n WheelDownPane send-keys -M",
            "bind-key -T copy-mode C-k send-keys -X scroll-up",
            "bind-key -T copy-mode C-j send-keys -X scroll-down",
            "bind-key -T copy-mode-vi C-k send-keys -X scroll-up",
            "bind-key -T copy-mode-vi C-j send-keys -X scroll-down",
        ]
        return "\(pathPreamble)mkdir -p ~/.shinphony && "
            + "printf '%s\\n' \(lines.map(quote).joined(separator: " ")) > ~/.shinphony/tmux.conf && "
            + "tmux source-file ~/.shinphony/tmux.conf >/dev/null 2>&1 || true"
    }

    public static func startupCommand(
        target: RemoteSessionTarget, workspacePath: String? = nil,
        configureTmux: Bool = false
    ) throws -> String {
        guard target.manager == .tmux else { throw TmuxProviderError.invalidTarget }
        var parts: [String] = []
        if configureTmux { parts.append(posixTmuxConfigCommand) }
        let path = workspacePath?.trimmingCharacters(in: .whitespaces)
        if let path, !path.isEmpty {
            parts.append("cd \(quote(path))")
        }
        parts.append("printf \"\\033]9;tty=%s\\007\" \"$(tty)\"")
        parts.append(try attachCommand(for: target))
        return parts.joined(separator: " && ")
    }

    public static func remoteTargetNamesSession(_ target: RemoteSessionTarget) -> Bool {
        target.notificationEvent == nil
            || (!target.name.isEmpty && target.name != "Task session")
    }

    public static func tmuxEventAttachCommand(target: RemoteSessionTarget) throws -> String {
        guard let binary = target.notificationBinary,
              matchesPattern(binary, "^[a-f0-9]{64}$"),
              let event = target.notificationEvent
        else { throw TmuxProviderError.invalidHookIdentity }
        let hook = hookCommand(binary: binary, event: event)
        let named = remoteTargetNamesSession(target)
        let session = target.sessionId
            ?? "=\(target.name.trimmingCharacters(in: .whitespaces))"
        let fallback = named
            ? "[ \"$r\" -ne 3 ] && tmux -u -f ~/.shinphony/tmux.conf attach-session -t \(quote(session))"
            : "false"
        return pathPreamble
            + "{ \(hook); r=$?; "
            + "if [ \"$r\" -ne 0 ]; then "
            + "printf '\\033]9;shinphony-attach-refused=exit_%s\\007' \"$r\"; "
            + "if \(fallback); then :; "
            + "else printf '\\033]9;shinphony-attach-gone\\007'; fi; "
            + "fi; }"
    }

    public static func uniqueSessionName(_ desired: String, existing: [String]) -> String {
        guard existing.contains(desired) else { return desired }
        var suffix = 2
        while existing.contains("\(desired)-\(suffix)") { suffix += 1 }
        return "\(desired)-\(suffix)"
    }

    public static func listSessions(run: TmuxCommandRunner) async throws -> [RemoteSessionTarget] {
        let result = try await run(listSessionsCommand)
        guard result.exitCode == 0 else {
            throw RemoteProviderException(failure: failure(
                for: TmuxAttachOutcome.classify(
                    exitCode: result.exitCode, stderr: result.stderr),
                stderr: result.stderr))
        }
        return parseSessions(result.stdout)
    }

    public static func createSession(
        name: String, directory: String?, operationId: String,
        run: TmuxCommandRunner
    ) async throws -> String {
        // No server yet: list-sessions exits non-zero (stderr is discarded), so there is nothing to collide with.
        // A missing tmux makes new-session fail below with its own reason.
        let listing = try await run(listSessionsCommand)
        let existing = listing.exitCode == 0 ? parseSessions(listing.stdout).map(\.name) : []
        let finalName = uniqueSessionName(name, existing: existing)
        let command = try createSessionCommand(
            name: finalName, directory: directory, operationId: operationId)
        let result = try await run(command)
        guard result.exitCode == 0 else {
            throw RemoteProviderException(failure: failure(
                for: TmuxAttachOutcome.classify(
                    exitCode: result.exitCode, stderr: result.stderr),
                stderr: result.stderr))
        }
        return finalName
    }

    public static func parseSessions(_ output: String) -> [RemoteSessionTarget] {
        let bytes = Array(output.utf8)
        let marker = Array(fieldMarker.utf8)
        var sessions: [RemoteSessionTarget] = []
        sessions.reserveCapacity(64)
        var lineStart = 0
        var index = 0
        while index <= bytes.count {
            if index == bytes.count || bytes[index] == 10 {
                var lineEnd = index
                if lineEnd > lineStart, bytes[lineEnd - 1] == 13 { lineEnd -= 1 }
                if let session = sessionLine(bytes, lineStart..<lineEnd, marker: marker) {
                    sessions.append(session)
                }
                lineStart = index + 1
            }
            index += 1
        }
        return sessions
    }

    private static func sessionLine(
        _ bytes: [UInt8], _ line: Range<Int>, marker: [UInt8]
    ) -> RemoteSessionTarget? {
        guard !line.isEmpty else { return nil }
        var ranges: [Range<Int>] = []
        var fieldStart = line.lowerBound
        var i = line.lowerBound
        while i < line.upperBound {
            if i + marker.count <= line.upperBound,
               bytes[i..<(i + marker.count)].elementsEqual(marker) {
                ranges.append(fieldStart..<i)
                i += marker.count
                fieldStart = i
            } else {
                i += 1
            }
        }
        ranges.append(fieldStart..<line.upperBound)
        guard ranges.count >= 6, !ranges[0].isEmpty else { return nil }
        func text(_ range: Range<Int>) -> String {
            String(decoding: bytes[range], as: UTF8.self)
        }
        func number(_ range: Range<Int>) -> Int? {
            var value = 0
            var digits = 0
            var negative = false
            var seenDigit = false
            for byte in bytes[range] {
                if !seenDigit, byte == 45 {
                    negative = true
                } else if byte >= 48, byte <= 57 {
                    value = value * 10 + Int(byte - 48)
                    digits += 1
                    seenDigit = true
                } else if seenDigit || byte != 32, byte != 9 {
                    return nil
                }
            }
            guard digits > 0 else { return nil }
            return negative ? -value : value
        }
        return RemoteSessionTarget(
            manager: .tmux,
            name: text(ranges[0]),
            isAttached: number(ranges[1]) != 0,
            windowCount: number(ranges[2]),
            sessionId: ranges[3].isEmpty ? nil : text(ranges[3]),
            serverPid: number(ranges[4]),
            sessionCreated: number(ranges[5]),
            directory: ranges.count > 6 ? sessionDirectory(text(ranges[6].lowerBound..<line.upperBound)) : nil)
    }

    public static func findOperation(_ output: String, _ id: String) -> [RemoteSessionTarget] {
        output.components(separatedBy: "\n")
            .filter { $0.hasSuffix("\(fieldMarker)\(id)") }
            .compactMap { line -> RemoteSessionTarget? in
                let fields = line.components(separatedBy: fieldMarker)
                guard fields.count >= 7 else { return nil }
                let target = RemoteSessionTarget(
                    manager: .tmux,
                    name: fields[0],
                    isAttached: Int(fields[1]) != 0,
                    windowCount: Int(fields[2]),
                    sessionId: fields[3],
                    serverPid: Int(fields[4]),
                    sessionCreated: Int(fields[5]),
                    directory: fields.count > 7
                        ? HcProvider.safePath(
                            fields[6..<(fields.count - 1)].joined(separator: fieldMarker))
                        : nil)
                guard target.isValid, target.sessionId != nil, target.serverPid != nil
                else { return nil }
                return target
            }
    }

    public static func parseWindows(_ output: String) -> [TmuxWindow] {
        output.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n")
            .compactMap { windowFromFields($0.splitFieldMarker()) }
    }

    public static func parseTree(_ output: String) -> [TmuxWindow] {
        var windows: [String: [Int: TmuxWindow]] = [:]
        var panes: [TmuxPane] = []
        var inPanes = false
        for raw in output.replacingOccurrences(of: "\r", with: "")
            .components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line == treePanesMarker {
                inPanes = true
                continue
            }
            if inPanes {
                if let pane = paneFromFields(line.splitFieldMarker()) { panes.append(pane) }
            } else if let window = windowFromFields(line.splitFieldMarker()) {
                var byIndex = windows[window.sessionName] ?? [:]
                if byIndex[window.index] == nil { byIndex[window.index] = window }
                windows[window.sessionName] = byIndex
            }
        }
        var result: [TmuxWindow] = []
        for session in windows.values {
            for window in session.values {
                result.append(window.withPanes(panes.filter {
                    $0.sessionName == window.sessionName && $0.windowIndex == window.index
                }))
            }
        }
        result.sort {
            $0.sessionName == $1.sessionName ? $0.index < $1.index : $0.sessionName < $1.sessionName
        }
        return result
    }

    public static func attachTraceRecord(
        _ observer: TmuxAttachOutcomeObserver
    ) -> TmuxAttachTraceRecord? {
        guard observer.refusal != nil || observer.gone else { return nil }
        return TmuxAttachTraceRecord(
            step: "connect", reason: "connect.attach_refused",
            outcome: observer.gone ? "fail" : "retry", mux: "tmux",
            refusal: observer.refusal, gone: observer.gone)
    }

    static func failure(for outcome: TmuxAttachOutcome, stderr: String) -> RemoteProviderFailure {
        let bounded = tmuxBoundedMessage(stderr)
        switch outcome {
        case .attached:
            return RemoteProviderFailure(.unavailable, L10n.Logic.tmuxUnexpected)
        case .noServer:
            return RemoteProviderFailure(
                .connection,
                L10n.Logic.tmuxNoServer)
        case .sessionMissing:
            return RemoteProviderFailure(
                .unavailable,
                bounded.isEmpty ? L10n.Logic.tmuxSessionMissing : bounded)
        case .refused(.notInstalled):
            return RemoteProviderFailure(
                .unsupported, L10n.Logic.tmuxNotInstalled)
        case .refused(.nested):
            return RemoteProviderFailure(
                .unsupported, L10n.Logic.tmuxNested)
        case .refused(.permissionDenied):
            return RemoteProviderFailure(
                .permissionDenied,
                bounded.isEmpty ? L10n.Logic.tmuxDenied : bounded)
        case .refused(.other(let message)):
            return RemoteProviderFailure(
                .unavailable, message.isEmpty ? "tmux failed." : message)
        }
    }

    private static func sessionDirectory(_ value: String) -> String? {
        let windowsDrive = value.utf8.count >= 3
            && value.utf8.first.map { ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122) } == true
            && value.utf8.dropFirst().first == 58
            && (value.utf8.dropFirst(2).first == 47 || value.utf8.dropFirst(2).first == 92)
        guard windowsDrive || value.hasPrefix("/") || value.hasPrefix("\\"),
              value.unicodeScalars.contains(where: { !CharacterSet.whitespaces.contains($0) }),
              value.utf16.count <= 4096,
              !value.utf16.contains(where: {
                  $0 < 32 || $0 == 127 || (0x202a...0x202e).contains($0)
                      || (0x2066...0x2069).contains($0)
              })
        else { return nil }
        return value
    }

    private static func hookCommand(binary: String, event: String) -> String {
        let root = "$HOME/.shinphony-agent"
        let current = "\(root)/shinphony-hook-\(binary)"
        let legacy = "\(root)/agent-\(binary)"
        return "\"$(if test -x \"\(current)\"; then printf %s \"\(current)\"; "
            + "else printf %s \"\(legacy)\"; fi)\" attach-event \(quote(event))"
    }

    private static func validateName(_ name: String) throws {
        guard !name.isEmpty, name.utf16.count <= 512,
              !name.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7f })
        else { throw TmuxProviderError.invalidName }
    }

    private static func validateDirectory(_ directory: String) throws {
        guard !directory.contains("\n"), !directory.contains("\r") else {
            throw TmuxProviderError.invalidRequest
        }
    }

    private static func validateOperation(_ operationId: String) throws {
        guard matchesPattern(operationId, "^[a-f0-9]{32}$") else {
            throw TmuxProviderError.invalidOperation
        }
    }

    private static func windowFromFields(_ fields: [String]) -> TmuxWindow? {
        guard fields.count >= 5, !fields[0].isEmpty, let index = Int(fields[1]) else {
            return nil
        }
        return TmuxWindow(
            sessionName: fields[0], index: index,
            name: HcProvider.safeMetadata(fields[2], max: 256) ?? "",
            active: fields[3] == "1", paneCount: Int(fields[4]) ?? 1)
    }

    private static func paneFromFields(_ fields: [String]) -> TmuxPane? {
        guard fields.count >= 7, !fields[0].isEmpty,
              let windowIndex = Int(fields[1]), let index = Int(fields[2])
        else { return nil }
        return TmuxPane(
            sessionName: fields[0], windowIndex: windowIndex, index: index,
            command: HcProvider.safeMetadata(fields[3], max: 128),
            directory: HcProvider.safePath(fields[4]), active: fields[5] == "1")
    }
}

private extension String {
    func splitFieldMarker() -> [String] {
        trimmingCharacters(in: .whitespaces).components(separatedBy: TmuxProvider.fieldMarker)
    }
}
