import Foundation

/// One Rex terminal block (port of the Rex fields of Dart
/// `RemoteSessionTarget`).
public struct RexTarget: Equatable, Sendable {
    public var block: String
    public var socket: String?
    public var instanceId: String?
    public var sessionId: String?
    public var sessionLabel: String?
    public var displayName: String?
    public var isAttached: Bool?
    public var observedAt: Date?

    public init(block: String, socket: String? = nil, instanceId: String? = nil, sessionId: String? = nil,
                sessionLabel: String? = nil, displayName: String? = nil, isAttached: Bool? = nil,
                observedAt: Date? = nil) {
        self.block = block
        self.socket = socket
        self.instanceId = instanceId
        self.sessionId = sessionId
        self.sessionLabel = sessionLabel
        self.displayName = displayName
        self.isAttached = isAttached
        self.observedAt = observedAt
    }

    public var title: String { displayName ?? block }

    public var identity: String {
        let parts: [Any] = [socket ?? NSNull(), instanceId ?? NSNull(), sessionId ?? NSNull(), block]
        let data = (try? JSONSerialization.data(withJSONObject: parts, options: [.withoutEscapingSlashes])) ?? Data()
        return "rex:" + String(decoding: data, as: UTF8.self)
    }

    /// The same pane across a Rex restart: the instance id is not part of it.
    public func sameTerminal(_ other: RexTarget) -> Bool {
        (socket == nil || other.socket == nil || socket == other.socket)
            && (sessionId == nil || other.sessionId == nil || sessionId == other.sessionId)
            && block == other.block
    }

    public var hasRoute: Bool {
        Self.matches(block, Self.blockPattern)
            && (instanceId.map { Self.matches($0, Self.uuidPattern) } ?? true)
            && (sessionId.map { Self.matches($0, Self.sessionPattern) } ?? true)
            && (socket.map(Self.isEndpointPath) ?? true)
    }

    public var hasIdentity: Bool {
        Self.matches(block, Self.blockPattern)
            && (instanceId.map { Self.matches($0, Self.uuidPattern) } ?? false)
            && (sessionId.map { Self.matches($0, Self.sessionPattern) } ?? false)
            && (socket.map(Self.isEndpointPath) ?? false)
    }

    public var isValid: Bool {
        let name = block.trimmingCharacters(in: .whitespacesAndNewlines)
        return hasRoute && !name.isEmpty && name.count <= 512 && !name.hasPrefix("-")
            && !name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7f }
    }

    static let blockPattern = #"\Ablock:[a-f0-9-]{36}\z"#
    static let sessionPattern = #"\Asession:[a-f0-9-]{36}\z"#
    static let uuidPattern = #"\A[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}\z"#
    static let pipePattern = #"\A\\\\\.\\pipe\\[A-Za-z0-9._-]{1,200}\z"#

    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    public static func isValidSocket(_ socket: String?) -> Bool {
        guard let socket else { return true }
        return !socket.isEmpty && socket.utf16.count <= 1024
            && !socket.utf16.contains { $0 < 0x20 || $0 == 0x7f }
            && (socket.hasPrefix("/") || socket.hasPrefix(#"\\.\pipe\"#))
    }

    public static func isPipe(_ socket: String?) -> Bool {
        guard let socket else { return false }
        return matches(socket, pipePattern) && !socket.contains("..")
    }

    public static func isEndpointPath(_ socket: String) -> Bool {
        (socket.hasPrefix("/") && isValidSocket(socket)) || isPipe(socket)
    }
}

public struct RexServerStatus: Equatable, Sendable {
    public let socket: String
    public let instance: String
    public let host: String

    public init(socket: String, instance: String, host: String) {
        self.socket = socket
        self.instance = instance
        self.host = host
    }
}

/// Port of Dart `RexProvider`: the status probe command and its parsing,
/// view -> targets, re-resolution after a restart, and locating a block.
public enum RexProvider {
    public static let binaryMarker = "__SHINPHONY_REX_BIN__"
    public static let terminalCreator = "com.superlogical.terminal"
    static let pipePrefix = "npipe:////./pipe/"
    static let pipeRoot = #"\\.\pipe\"#
    /// U+2018–U+201B are single quotes to PowerShell too (audit #604 F-P0-4).
    static let windowsBinaryPattern = #"\A[A-Za-z]:\\[^'"%&|<>^!\x00-\x1f\x7f\x{2018}-\x{201B}]{0,1000}\\rex\.exe\z"#

    public static func pipeEndpoint(_ pipe: String) -> String {
        pipePrefix + pipe.dropFirst(pipeRoot.count)
    }

    static func quote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    public static func powerShell(_ script: String) -> String {
        var bytes = [UInt8]()
        for unit in script.utf16 {
            bytes.append(UInt8(unit & 0xff))
            bytes.append(UInt8(unit >> 8))
        }
        return "powershell.exe -NoLogo -NoProfile -EncodedCommand \(Data(bytes).base64EncodedString())"
    }

    /// True for the five characters PowerShell treats as single quotes:
    /// ASCII apostrophe (U+0027) and U+2018–U+201B (audit #604 F-P0-4).
    public static func isPowerShellSingleQuote(_ codeUnit: UInt16) -> Bool {
        codeUnit == 0x0027 || (codeUnit >= 0x2018 && codeUnit <= 0x201B)
    }

    /// Wraps `value` in PowerShell single quotes, doubling all five quote code units.
    public static func quotePowerShell(_ value: String) -> String {
        var units: [UInt16] = [0x0027]
        units.reserveCapacity(value.utf16.count + 2)
        for unit in value.utf16 {
            if isPowerShellSingleQuote(unit) { units.append(unit) }
            units.append(unit)
        }
        units.append(0x0027)
        return String(utf16CodeUnits: units, count: units.count)
    }

    /// Decodes a command produced by `powerShell(_:)` back into its PowerShell script.
    public static func decodePowerShell(_ command: String) -> String? {
        let prefix = "powershell.exe -NoLogo -NoProfile -EncodedCommand "
        guard command.hasPrefix(prefix) else { return nil }
        let encoded = String(command.dropFirst(prefix.count))
        guard let data = Data(base64Encoded: encoded), data.count % 2 == 0 else { return nil }
        var units: [UInt16] = []
        units.reserveCapacity(data.count / 2)
        var i = 0
        let bytes = [UInt8](data)
        while i < bytes.count {
            units.append(UInt16(bytes[i]) | (UInt16(bytes[i + 1]) << 8))
            i += 2
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    public static func isValidWindowsBinary(_ path: String) -> Bool {
        path.range(of: windowsBinaryPattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    public static func posixDialCommand(socket: String) throws -> String {
        guard socket.hasPrefix("/"), RexTarget.isValidSocket(socket) else {
            throw RexFailure("invalid_target")
        }
        return """
        rex_bin=$(command -v rex 2>/dev/null)
        if [ -z "$rex_bin" ] && [ -x "$HOME/.local/bin/rex" ]; then rex_bin="$HOME/.local/bin/rex"; fi
        [ -n "$rex_bin" ] || exit 127
        exec "$rex_bin" __internal dial-stdio --server \(quote(unixURI(socket)))
        """
    }

    public static func resolveNativeWindows(expectedSocket: String?, nativeWindows: Bool) -> Bool {
        nativeWindows || RexTarget.isPipe(expectedSocket)
    }

    public static func parseProbe(
        exitCode: Int?,
        denied: Bool,
        output: String,
        expectedSocket: String? = nil,
        nativeWindows: Bool = false
    ) throws -> RexProbeResult {
        let windows = resolveNativeWindows(expectedSocket: expectedSocket, nativeWindows: nativeWindows)
        guard exitCode == 0 else {
            throw statusFailure(exitCode: exitCode, denied: denied)
        }
        let parsed = try statusOutput(output, nativeWindows: windows)
        let server = try serverStatus(parsed.status, nativeWindows: windows)
        if let expectedSocket, server.socket != expectedSocket {
            throw RexFailure("target_changed")
        }
        return RexProbeResult(server: server, binary: parsed.binary, nativeWindows: windows)
    }

    static func unixURI(_ path: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "%;?#")
        return "unix://" + (path.addingPercentEncoding(withAllowedCharacters: allowed) ?? path)
    }

    public static func statusCommand(socket: String? = nil, nativeWindows: Bool = false) throws -> String {
        if nativeWindows {
            if let socket, !RexTarget.isPipe(socket) { throw RexFailure("invalid_target") }
            let server = socket.map { "--server '\(pipeEndpoint($0))' " } ?? ""
            return powerShell("""
            [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
            $rex = Get-Command rex -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
            $rexPath = if ($rex) { $rex.Source } else { $null }
            if (!$rexPath) {
              $candidate = "$env:ProgramFiles\\Rex Server\\rex.exe"
              if (Test-Path -LiteralPath $candidate -PathType Leaf) { $rexPath = $candidate }
            }
            if (!$rexPath) { exit 127 }
            [Console]::WriteLine('\(binaryMarker) ' + $rexPath)
            & $rexPath --autostart=false --timeout 3s \(server)server status --json
            exit $LASTEXITCODE
            """)
        }
        if let socket, !socket.hasPrefix("/") || !RexTarget.isValidSocket(socket) {
            throw RexFailure("invalid_target")
        }
        let server = socket.map { "--server \(quote(unixURI($0))) " } ?? ""
        return """
        rex_bin=$(command -v rex 2>/dev/null)
        if [ -z "$rex_bin" ] && [ -x "$HOME/.local/bin/rex" ]; then rex_bin="$HOME/.local/bin/rex"; fi
        [ -n "$rex_bin" ] || exit 127
        exec "$rex_bin" --autostart=false --timeout 3s \(server)server status --json
        """
    }

    public static func statusFailure(exitCode: Int?, denied: Bool) -> RexFailure {
        RexFailure(exitCode == 127 ? "not_installed" : denied ? "permission_denied" : "server_stopped")
    }

    public static func statusOutput(_ output: String, nativeWindows: Bool) throws -> (status: Any?, binary: String?) {
        if !nativeWindows {
            return (try? JSONSerialization.jsonObject(with: Data(output.utf8), options: [.fragmentsAllowed]), nil)
        }
        let normalized = output
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")
        func stripBOM(_ line: String) -> String {
            line.hasPrefix("\u{FEFF}") ? String(line.dropFirst()) : line
        }
        guard let index = lines.firstIndex(where: { stripBOM($0).hasPrefix(binaryMarker + " ") }) else {
            throw RexFailure("invalid_status")
        }
        let markerLine = stripBOM(lines[index])
        let binary = markerLine.dropFirst(binaryMarker.count + 1).trimmingCharacters(in: .whitespaces)
        guard isValidWindowsBinary(binary) else {
            throw RexFailure("invalid_status")
        }
        let json = lines[(index + 1)...].joined(separator: "\n")
        return (try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed]), binary)
    }

    public static func dialCommand(binary: String, pipe: String) throws -> String {
        guard isValidWindowsBinary(binary), RexTarget.isPipe(pipe) else {
            throw RexFailure("invalid_target")
        }
        return powerShell("& '\(binary)' __internal dial-stdio --server \(pipeEndpoint(pipe))")
    }

    public static func serverStatus(_ status: Any?, nativeWindows: Bool = false) throws -> RexServerStatus {
        guard let status = status as? [String: Any],
              let revision = RexJSONCoding.int(status["api_revision"]),
              let instance = status["instance_id"] as? String,
              let host = status["host_id"] as? String else {
            throw RexFailure("invalid_status")
        }
        guard revision >= RexControl.revision else { throw RexFailure("update_required") }
        let raw = status["endpoint"] as? String ?? ""
        let socket: String?
        if nativeWindows {
            let pipe = raw.hasPrefix(pipePrefix) ? pipeRoot + raw.dropFirst(pipePrefix.count) : nil
            socket = RexTarget.isPipe(pipe) ? pipe : nil
        } else if let endpoint = URLComponents(string: raw), endpoint.scheme == "unix",
                  (endpoint.host ?? "").isEmpty, endpoint.port == nil,
                  let path = endpoint.percentEncodedPath.removingPercentEncoding,
                  !path.isEmpty, path.hasPrefix("/"), RexTarget.isValidSocket(path) {
            socket = path
        } else {
            socket = nil
        }
        guard let socket else {
            throw RexFailure(nativeWindows ? "local_pipe_required" : "local_socket_required")
        }
        return RexServerStatus(socket: socket, instance: instance, host: host)
    }

    static func safeMetadata(_ value: Any?, max: Int = 512) -> String? {
        guard let value = value as? String,
              !value.trimmingCharacters(in: .whitespaces).isEmpty,
              value.utf16.count <= max,
              !value.utf16.contains(where: { $0 < 32 || $0 == 127 || (0x202a...0x202e).contains($0)
                  || (0x2066...0x2069).contains($0) }) else {
            return nil
        }
        return value.trimmingCharacters(in: .whitespaces)
    }

    public static func targets(view: [String: Any], socket: String, instance: String, host: String,
                               now: Date = Date()) throws -> [RexTarget] {
        guard let session = view["session_id"] as? String, let windows = view["windows"] as? [Any] else {
            throw RexFailure("invalid_view")
        }
        var result: [RexTarget] = []
        for case let window as [String: Any] in windows {
            guard let layers = window["layers"] as? [Any] else { continue }
            for case let layer as [String: Any] in layers {
                guard let blocks = layer["blocks"] as? [Any] else { continue }
                for case let block as [String: Any] in blocks {
                    guard block["creator_name"] as? String == terminalCreator,
                          block["host_id"] as? String == host,
                          let id = block["block_id"] as? String else { continue }
                    let sessionLabel = safeMetadata(view["label"])
                    let blockLabel = safeMetadata(block["label"])
                    let display = [sessionLabel, blockLabel == "shell" ? nil : blockLabel]
                        .compactMap { $0 }.joined(separator: " · ")
                    let target = RexTarget(
                        block: id, socket: socket, instanceId: instance, sessionId: session,
                        sessionLabel: sessionLabel, displayName: display.isEmpty ? nil : display,
                        isAttached: !(block["owner"] == nil || block["owner"] is NSNull), observedAt: now)
                    if target.isValid { result.append(target) }
                }
            }
        }
        return result
    }

    public static func reresolve(_ saved: RexTarget, in current: [RexTarget]) throws -> RexTarget {
        guard let found = current.first(where: saved.sameTerminal) else { throw RexFailure("target_gone") }
        return found
    }

    public static func locate(
        block: String,
        sessions: () async throws -> [String],
        view: (String) async throws -> [RexTarget]
    ) async throws -> RexTarget {
        let ids = try await sessions()
        guard ids.count <= 128 else { throw RexFailure("session_limit") }
        for id in ids {
            do {
                if let found = try await view(id).first(where: { $0.block == block }) { return found }
            } catch let failure as RexFailure where failure.code == "session_not_found" {
                continue
            }
        }
        throw RexFailure("target_gone")
    }

    public static func readView(_ control: RexControl, session: String) async throws -> [String: Any] {
        let attached = try await control.call("session.attach", ["session_id": session])
        guard let view = attached["view"] as? [String: Any] else { throw RexFailure("invalid_view") }
        return view
    }

    public static func sessionIds(_ control: RexControl) async throws -> [String] {
        guard let rows = try await control.call("session.list")["sessions"] as? [Any] else {
            throw RexFailure("session_limit")
        }
        return rows.compactMap { ($0 as? [String: Any])?["session_id"] as? String }
    }
}
