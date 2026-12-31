import Foundation
import ShinL10n
import ShinModels
import ShinMosh

public let shinphonyMoshServerMissingMarker = "__SHINPHONY_MOSH_SERVER_MISSING__"

public enum MoshBootstrapErrorKind: String, Equatable, Sendable, CaseIterable {
    case missingServer
    case invalidConnectLine
    case invalidPort
    case invalidKey
    case permissionDenied
    case processExited
    case timedOut
}

public struct MoshBootstrapError: Error, Equatable, Sendable, CustomStringConvertible {
    public let kind: MoshBootstrapErrorKind
    public let output: String?

    public init(_ kind: MoshBootstrapErrorKind, output: String? = nil) {
        self.kind = kind
        self.output = output
    }

    public var description: String {
        let trimmed = output?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let suffix = trimmed.isEmpty ? "" : ": \(trimmed)"
        return L10n.Logic.moshBootstrapFailed(kind.rawValue, suffix)
    }

    public var providerFailure: RemoteProviderFailure {
        switch kind {
        case .missingServer:
            return RemoteProviderFailure(
                .unavailable,
                L10n.Logic.moshMissingServer
            )
        case .invalidConnectLine:
            return RemoteProviderFailure(
                .unavailable,
                L10n.Logic.moshInvalidConnectLine
            )
        case .invalidPort:
            return RemoteProviderFailure(
                .unavailable,
                L10n.Logic.moshInvalidPort
            )
        case .invalidKey:
            return RemoteProviderFailure(
                .unavailable,
                L10n.Logic.moshInvalidKey
            )
        case .permissionDenied:
            return RemoteProviderFailure(
                .permissionDenied,
                L10n.Logic.moshPermissionDenied
            )
        case .processExited:
            return RemoteProviderFailure(
                .unavailable,
                L10n.Logic.moshProcessExited
            )
        case .timedOut:
            return RemoteProviderFailure(
                .timeout,
                L10n.Logic.moshTimedOut
            )
        }
    }
}

public struct MoshServerConnectInfo: Equatable, Sendable {
    public let port: UInt16
    public let key: String
    public let serverPid: Int?
    public let rawOutput: String

    public init(port: UInt16, key: String, serverPid: Int? = nil, rawOutput: String) {
        self.port = port
        self.key = key
        self.serverPid = serverPid
        self.rawOutput = rawOutput
    }
}

public struct MoshBootstrapResult: Equatable, Sendable {
    public let host: String
    public let port: UInt16
    public let key: String
    public let rawOutput: String
    public let serverPid: Int?

    public init(host: String, port: UInt16, key: String, rawOutput: String, serverPid: Int? = nil) {
        self.host = host
        self.port = port
        self.key = key
        self.rawOutput = rawOutput
        self.serverPid = serverPid
    }

    public var displayEndpoint: String {
        "\(host):\(port)"
    }

    public var endpoint: MoshEndpoint {
        MoshEndpoint(host: host, port: port, keyBase64: key)
    }

    public static func from(
        profile: ServerProfile,
        settings: MoshSettings,
        info: MoshServerConnectInfo
    ) -> MoshBootstrapResult {
        from(sshHost: profile.host, settings: settings, info: info)
    }

    public static func from(
        sshHost: String,
        settings: MoshSettings,
        info: MoshServerConnectInfo
    ) -> MoshBootstrapResult {
        let normalized = settings.normalized()
        return MoshBootstrapResult(
            host: normalized.udpHost ?? sshHost,
            port: info.port,
            key: info.key,
            rawOutput: info.rawOutput,
            serverPid: info.serverPid
        )
    }
}

public enum MoshServerOutputParser {
    private static let pidRegex = try! NSRegularExpression(pattern: #"pid\s*=\s*([0-9]+)"#)

    public static func parse(_ output: String) throws -> MoshServerConnectInfo {
        let normalized = output.replacingOccurrences(of: "\r\n", with: "\n")
        var firstConnectError: MoshBootstrapErrorKind?

        for rawLine in normalized.split(separator: "\n", omittingEmptySubsequences: false) {
            guard let markerRange = rawLine.range(of: "MOSH CONNECT") else { continue }

            let connectLine = rawLine[markerRange.lowerBound...]
            let fields = connectLine
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            if fields.count < 4 {
                firstConnectError = firstConnectError ?? .invalidConnectLine
                continue
            }
            if fields[0] != "MOSH" || fields[1] != "CONNECT" {
                firstConnectError = firstConnectError ?? .invalidConnectLine
                continue
            }

            guard let portValue = Int(fields[2]), (1...65535).contains(portValue) else {
                firstConnectError = firstConnectError ?? .invalidPort
                continue
            }

            let key = fields[3]
            guard isValidMoshKey(key) else {
                firstConnectError = firstConnectError ?? .invalidKey
                continue
            }

            return MoshServerConnectInfo(
                port: UInt16(portValue),
                key: key,
                serverPid: parsePid(normalized),
                rawOutput: normalized
            )
        }

        if let classified = classifyFailure(normalized) {
            throw MoshBootstrapError(classified, output: normalized)
        }
        throw MoshBootstrapError(
            firstConnectError ?? .invalidConnectLine,
            output: normalized
        )
    }

    public static func classifyFailure(_ output: String) -> MoshBootstrapErrorKind? {
        let lower = output.lowercased()
        if lower.contains("permission denied") {
            return .permissionDenied
        }
        if output.contains(shinphonyMoshServerMissingMarker) {
            return .missingServer
        }
        if lower.contains("command not found") && lower.contains("mosh-server") {
            return .missingServer
        }
        if lower.contains("mosh-server")
            && (lower.contains("not found") || lower.contains("no such file or directory"))
        {
            return .missingServer
        }
        return nil
    }

    public static func decodeOutput(stdout: Data, stderr: Data) -> String {
        let out = String(decoding: stdout, as: UTF8.self)
        let err = String(decoding: stderr, as: UTF8.self)
        return [out, err].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private static func parsePid(_ output: String) -> Int? {
        let nsOutput = output as NSString
        let range = NSRange(location: 0, length: nsOutput.length)
        guard let match = pidRegex.firstMatch(in: output, range: range),
              match.numberOfRanges > 1
        else {
            return nil
        }
        let pidRange = match.range(at: 1)
        guard pidRange.location != NSNotFound else { return nil }
        return Int(nsOutput.substring(with: pidRange))
    }

    private static func isValidMoshKey(_ key: String) -> Bool {
        let bytes = Array(key.utf8)
        guard bytes.count == 22 else { return false }
        return bytes.allSatisfy { unit in
            (unit >= 65 && unit <= 90)
                || (unit >= 97 && unit <= 122)
                || (unit >= 48 && unit <= 57)
                || unit == 43
                || unit == 45
                || unit == 47
                || unit == 95
        }
    }
}

public enum MoshBootstrapCommand {
    public static let missingServerMarker = shinphonyMoshServerMissingMarker
    public static let defaultStartup = #"exec ${SHELL:-/bin/sh} -l"#
    public static let defaultLocale = "C.UTF-8"

    public static func quotePosixShell(_ value: String) -> String {
        if value.isEmpty { return "''" }
        return "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    public static func build(
        settings: MoshSettings,
        startup: String = defaultStartup,
        locale: String = defaultLocale
    ) -> String {
        let normalized = settings.normalized()
        let safeLocale = sanitizeLocale(locale)
        let body = """
        export LANG="${LANG:-\(safeLocale)}";
        export LC_ALL="${LC_ALL:-\(safeLocale)}";
        if ! command -v mosh-server >/dev/null 2>&1; then echo "\(missingServerMarker)"; exit 127; fi;
        mosh-server new -s -c 256 -p \(normalized.portRangeStart):\(normalized.portRangeEnd) -- /bin/sh -lc \(quotePosixShell(startup)) 2>&1

        """
        return "sh -lc \(quotePosixShell(body))"
    }

    private static func sanitizeLocale(_ locale: String) -> String {
        let trimmed = locale.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.utf8.allSatisfy({ unit in
                  (unit >= 65 && unit <= 90)
                      || (unit >= 97 && unit <= 122)
                      || (unit >= 48 && unit <= 57)
                      || unit == 45
                      || unit == 46
                      || unit == 64
                      || unit == 95
              })
        else {
            return defaultLocale
        }
        return trimmed
    }
}

public struct MoshBootstrapCommandOutput: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: Data
    public let stderr: Data

    public init(exitCode: Int32, stdout: Data = Data(), stderr: Data = Data()) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public typealias MoshBootstrapCommandRunner = @Sendable (String) async throws -> MoshBootstrapCommandOutput

public enum MoshBootstrap {
    public static func bootstrap(
        profile: ServerProfile,
        startup: String = MoshBootstrapCommand.defaultStartup,
        locale: String = MoshBootstrapCommand.defaultLocale,
        run: MoshBootstrapCommandRunner
    ) async throws -> MoshBootstrapResult {
        guard let settings = profile.moshSettings?.normalized() else {
            throw MoshBootstrapError(
                .invalidConnectLine,
                output: L10n.Logic.moshNotEnabled
            )
        }
        return try await bootstrap(
            sshHost: profile.host,
            settings: settings,
            startup: startup,
            locale: locale,
            run: run
        )
    }

    public static func bootstrap(
        sshHost: String,
        settings: MoshSettings,
        startup: String = MoshBootstrapCommand.defaultStartup,
        locale: String = MoshBootstrapCommand.defaultLocale,
        run: MoshBootstrapCommandRunner
    ) async throws -> MoshBootstrapResult {
        let normalized = settings.normalized()
        let command = MoshBootstrapCommand.build(
            settings: normalized,
            startup: startup,
            locale: locale
        )
        let result: MoshBootstrapCommandOutput
        do {
            result = try await run(command)
        } catch is RemoteProbeTimeout {
            throw MoshBootstrapError(.timedOut)
        }

        let output = MoshServerOutputParser.decodeOutput(
            stdout: result.stdout,
            stderr: result.stderr
        )
        if let classified = MoshServerOutputParser.classifyFailure(output) {
            throw MoshBootstrapError(classified, output: output)
        }
        if result.exitCode != 0 {
            throw MoshBootstrapError(
                .processExited,
                output: output.isEmpty ? "exit \(result.exitCode)" : output
            )
        }

        let info = try MoshServerOutputParser.parse(output)
        return MoshBootstrapResult.from(
            sshHost: sshHost,
            settings: normalized,
            info: info
        )
    }
}
