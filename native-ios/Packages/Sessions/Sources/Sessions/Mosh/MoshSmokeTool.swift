import Foundation
import ShinModels
import ShinMosh

public enum MoshSmokeOptionError: Error, Equatable, Sendable {
    case unexpectedPositional(String)
    case missingValue(String)
    case invalidInteger(String)
}

public struct MoshSmokeOptions: Equatable, Sendable {
    public let help: Bool
    public let directEndpoint: MoshEndpoint?
    public let sshHost: String?
    public let sshUser: String?
    public let sshPort: Int
    public let password: String?
    public let identityFiles: [String]
    public let passphrase: String?
    public let udpHost: String?
    public let moshPortStart: Int
    public let moshPortEnd: Int
    public let marker: String
    public let timeoutSeconds: Int

    public init(
        help: Bool = false,
        directEndpoint: MoshEndpoint? = nil,
        sshHost: String? = nil,
        sshUser: String? = nil,
        sshPort: Int = 22,
        password: String? = nil,
        identityFiles: [String] = [],
        passphrase: String? = nil,
        udpHost: String? = nil,
        moshPortStart: Int = 60000,
        moshPortEnd: Int = 60010,
        marker: String = "",
        timeoutSeconds: Int = 10
    ) {
        self.help = help
        self.directEndpoint = directEndpoint
        self.sshHost = sshHost
        self.sshUser = sshUser
        self.sshPort = sshPort
        self.password = password
        self.identityFiles = identityFiles
        self.passphrase = passphrase
        self.udpHost = udpHost
        self.moshPortStart = moshPortStart
        self.moshPortEnd = moshPortEnd
        self.marker = marker
        self.timeoutSeconds = timeoutSeconds
    }

    public static func parse(
        _ args: [String],
        environment: [String: String] = [:],
        isWindows: Bool = false
    ) throws -> MoshSmokeOptions {
        let values = try parseArgs(args)
        let help = values["help"] != nil || values["h"] != nil

        let directHost = values["host"]?.last ?? environment["SHINPHONY_MOSH_HOST"]
        let directPort = try intOption(
            values["port"]?.last ?? environment["SHINPHONY_MOSH_PORT"],
            fallback: 0
        )
        let directKey = values["key"]?.last ?? environment["SHINPHONY_MOSH_KEY"]
        let directEndpoint: MoshEndpoint?
        if let directHost,
           let directKey,
           (1...65535).contains(directPort)
        {
            directEndpoint = MoshEndpoint(
                host: directHost,
                port: UInt16(directPort),
                keyBase64: directKey
            )
        } else {
            directEndpoint = nil
        }

        let marker = values["marker"]?.last
            ?? environment["SHINPHONY_MOSH_MARKER"]
            ?? defaultMarker()

        return MoshSmokeOptions(
            help: help,
            directEndpoint: directEndpoint,
            sshHost: values["ssh-host"]?.last ?? environment["SHINPHONY_MOSH_SSH_HOST"],
            sshUser: values["ssh-user"]?.last ?? environment["SHINPHONY_MOSH_SSH_USER"],
            sshPort: try intOption(
                values["ssh-port"]?.last ?? environment["SHINPHONY_MOSH_SSH_PORT"],
                fallback: 22
            ),
            password: values["password"]?.last ?? environment["SHINPHONY_MOSH_SSH_PASSWORD"],
            identityFiles: listOption(
                values["identity-file"],
                envValue: environment["SHINPHONY_MOSH_SSH_IDENTITY_FILE"],
                isWindows: isWindows
            ),
            passphrase: values["passphrase"]?.last ?? environment["SHINPHONY_MOSH_SSH_PASSPHRASE"],
            udpHost: values["udp-host"]?.last ?? environment["SHINPHONY_MOSH_UDP_HOST"],
            moshPortStart: try intOption(
                values["mosh-port-start"]?.last ?? environment["SHINPHONY_MOSH_PORT_START"],
                fallback: 60000
            ),
            moshPortEnd: try intOption(
                values["mosh-port-end"]?.last ?? environment["SHINPHONY_MOSH_PORT_END"],
                fallback: 60010
            ),
            marker: marker,
            timeoutSeconds: try intOption(
                values["timeout-seconds"]?.last ?? environment["SHINPHONY_MOSH_TIMEOUT_SECONDS"],
                fallback: 10
            )
        )
    }

    private static func parseArgs(_ args: [String]) throws -> [String: [String]] {
        var values: [String: [String]] = [:]
        var index = 0
        while index < args.count {
            let arg = args[index]
            guard arg.hasPrefix("--") else {
                throw MoshSmokeOptionError.unexpectedPositional(arg)
            }
            let raw = String(arg.dropFirst(2))
            if raw == "help" || raw == "h" {
                values[raw] = ["true"]
                index += 1
                continue
            }
            if let equals = raw.firstIndex(of: "=") {
                let key = String(raw[..<equals])
                let value = String(raw[raw.index(after: equals)...])
                values[key, default: []].append(value)
                index += 1
                continue
            }
            guard index + 1 < args.count else {
                throw MoshSmokeOptionError.missingValue(raw)
            }
            values[raw, default: []].append(args[index + 1])
            index += 2
        }
        return values
    }

    private static func listOption(
        _ values: [String]?,
        envValue: String?,
        isWindows: Bool
    ) -> [String] {
        var combined: [String] = values ?? []
        if let envValue {
            let separator: Character = isWindows ? ";" : ":"
            combined.append(contentsOf: envValue.split(separator: separator).map(String.init))
        }
        return combined.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private static func intOption(_ value: String?, fallback: Int) throws -> Int {
        guard let value, !value.isEmpty else { return fallback }
        guard let parsed = Int(value) else {
            throw MoshSmokeOptionError.invalidInteger(value)
        }
        return parsed
    }

    private static func defaultMarker() -> String {
        let micros = Int64((Date().timeIntervalSince1970 * 1_000_000).rounded())
        return "__SHINPHONY_MOSH_SMOKE_\(micros)__"
    }
}

public struct MoshSmokeResult: Equatable, Sendable {
    public let endpoint: MoshEndpoint
    public let marker: String
    public let output: String
    public let elapsedMs: Int
    public let attempts: Int

    public init(
        endpoint: MoshEndpoint,
        marker: String,
        output: String,
        elapsedMs: Int = 0,
        attempts: Int = 1
    ) {
        self.endpoint = endpoint
        self.marker = marker
        self.output = output
        self.elapsedMs = elapsedMs
        self.attempts = attempts
    }

    public var outputTail: String {
        let maxLength = 512
        guard output.count > maxLength else { return output }
        return String(output.suffix(maxLength))
    }

    public func toJSONObject() -> [String: JSONValue] {
        [
            "ok": .bool(true),
            "host": .string(endpoint.host),
            "port": .int(Int(endpoint.port)),
            "marker": .string(marker),
            "elapsedMs": .int(elapsedMs),
            "attempts": .int(attempts),
            "outputBytes": .int(output.utf8.count),
            "outputTail": .string(outputTail),
        ]
    }
}

public enum MoshSmokeTool {
    public static func resolveIdentityFilePaths(
        _ identityFiles: [String],
        environment: [String: String],
        isWindows: Bool = false,
        host: String? = nil,
        port: Int? = nil,
        username: String? = nil,
        hostAlias: String? = nil
    ) -> [String] {
        identityFiles.map { identityFile in
            OpenSshConfigParser.resolveLocalIdentityFilePath(
                identityFile,
                environment: environment,
                isWindows: isWindows,
                host: host,
                port: port,
                username: username,
                hostAlias: hostAlias
            )
        }
    }

    public static func defaultIdentityFiles(
        environment: [String: String],
        isWindows: Bool = false
    ) -> [String] {
        let home = OpenSshConfigParser.resolveLocalIdentityFilePath(
            "~",
            environment: environment,
            isWindows: isWindows
        )
        guard home != "~", !home.isEmpty else { return [] }
        let separator = isWindows ? "\\" : "/"
        let sshDir = "\(home)\(separator).ssh"
        return [
            "\(sshDir)\(separator)id_rsa",
            "\(sshDir)\(separator)id_ecdsa",
            "\(sshDir)\(separator)id_ecdsa_sk",
            "\(sshDir)\(separator)id_ed25519",
            "\(sshDir)\(separator)id_ed25519_sk",
        ]
    }
}
