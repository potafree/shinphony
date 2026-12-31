import CryptoKit
import Foundation

public enum LastHopMode: String, Equatable, Sendable, Codable, CaseIterable {
    case proxyJump
    case remoteSsh

    public static func byName(_ name: String?) -> LastHopMode {
        guard let name, let mode = LastHopMode(rawValue: name) else { return .proxyJump }
        return mode
    }
}

public enum AuthMethod: String, Equatable, Sendable, Codable, CaseIterable {
    case password
    case sshKey

    public static func byName(_ name: String?) -> AuthMethod {
        guard let name, let method = AuthMethod(rawValue: name) else { return .password }
        return method
    }
}

public enum ServerColorTag: String, Equatable, Sendable, Codable, CaseIterable {
    case automatic
    case slate
    case blue
    case cyan
    case green
    case amber
    case orange
    case red
    case purple
    case pink

    public static func byName(_ name: String?) -> ServerColorTag {
        guard let name, let tag = ServerColorTag(rawValue: name) else { return .automatic }
        return tag
    }
}

public enum AppColorMode: String, Equatable, Sendable, Codable, CaseIterable {
    case system
    case light
    case dark

    public static func byName(_ name: String?) -> AppColorMode {
        guard let name, let mode = AppColorMode(rawValue: name) else { return .system }
        return mode
    }
}

public struct JumpHostTarget: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var username: String?
    public var jumpName: String

    public init(host: String, port: Int = 22, username: String? = nil, jumpName: String) {
        self.host = host
        self.port = port
        self.username = username
        self.jumpName = jumpName
    }

    public var destination: String {
        let user = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let formatted = formatSshAddressHost(host)
        return user.isEmpty ? formatted : "\(user)@\(formatted)"
    }

    public var displayAddress: String {
        port == 22 ? destination : "\(destination):\(port)"
    }
}

public struct MoshSettings: Equatable, Sendable {
    public var udpHost: String?
    public var portRangeStart: Int
    public var portRangeEnd: Int
    public var unknownFields: [String: JSONValue]

    public init(udpHost: String? = nil, portRangeStart: Int = 60000, portRangeEnd: Int = 60010, unknownFields: [String: JSONValue] = [:]) {
        self.udpHost = udpHost
        self.portRangeStart = portRangeStart
        self.portRangeEnd = portRangeEnd
        self.unknownFields = unknownFields
    }

    public var displayPortRange: String {
        portRangeStart == portRangeEnd ? "\(portRangeStart)" : "\(portRangeStart)-\(portRangeEnd)"
    }

    public func normalized() -> MoshSettings {
        let start = min(max(portRangeStart, 1), 65535)
        let end = min(max(portRangeEnd, 1), 65535)
        return MoshSettings(
            udpHost: blankToNull(udpHost),
            portRangeStart: start <= end ? start : end,
            portRangeEnd: start <= end ? end : start,
            unknownFields: unknownFields
        )
    }

    func jsonObject() -> [String: JSONValue] {
        var object = unknownFields
        object["udpHost"] = udpHost.map(JSONValue.string) ?? .null
        object["portRangeStart"] = .int(portRangeStart)
        object["portRangeEnd"] = .int(portRangeEnd)
        return object
    }

    init(object: [String: JSONValue]) {
        udpHost = object.stringValue("udpHost")
        portRangeStart = object.intValue("portRangeStart", fallback: 60000)
        portRangeEnd = object.intValue("portRangeEnd", fallback: 60010)
        unknownFields = object.unknownFields(knownKeys: ["udpHost", "portRangeStart", "portRangeEnd"])
    }
}

extension MoshSettings: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(object: try container.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}

public struct SshJumpHost: Equatable, Sendable {
    public var id: String
    public var name: String?
    public var host: String
    public var port: Int
    public var username: String?
    public var identityFile: String?
    public var identityKeyId: String?
    public var protectedPasswordRef: String?
    public var protectedPasswordBinding: String?
    public var passwordRemoved: Bool
    public var authMethod: AuthMethod?
    public var linkedServerId: String?
    public var inheritIdentity: Bool
    public var credentialSourceId: String?
    public var allowSecretFallback: Bool
    public var unknownFields: [String: JSONValue]

    public init(
        id: String? = nil,
        name: String? = nil,
        host: String,
        port: Int = 22,
        username: String? = nil,
        identityFile: String? = nil,
        identityKeyId: String? = nil,
        protectedPasswordRef: String? = nil,
        protectedPasswordBinding: String? = nil,
        passwordRemoved: Bool = false,
        authMethod: AuthMethod? = nil,
        linkedServerId: String? = nil,
        inheritIdentity: Bool = true,
        credentialSourceId: String? = nil,
        allowSecretFallback: Bool = true,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.id = id ?? newUUIDString()
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.identityFile = identityFile
        self.identityKeyId = identityKeyId
        self.protectedPasswordRef = protectedPasswordRef
        self.protectedPasswordBinding = protectedPasswordBinding
        self.passwordRemoved = passwordRemoved
        self.authMethod = authMethod
        self.linkedServerId = linkedServerId
        self.inheritIdentity = inheritIdentity
        self.credentialSourceId = credentialSourceId
        self.allowSecretFallback = allowSecretFallback
        self.unknownFields = unknownFields
    }

    public var credentialOwner: String {
        credentialSourceId ?? linkedServerId ?? id
    }

    public var hasOwnIdentity: Bool {
        !(identityKeyId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            || !(identityFile?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    public func effectiveIdentityKeyId(destination: ServerProfile) -> String? {
        (hasOwnIdentity || !inheritIdentity) ? identityKeyId : destination.identityKeyId
    }

    public func effectiveIdentityFile(destination: ServerProfile) -> String? {
        (hasOwnIdentity || !inheritIdentity) ? identityFile : destination.identityFile
    }

    public var displayAddress: String {
        let userPrefix = (username == nil || username!.isEmpty) ? "" : "\(username!)@"
        let displayHost = formatSshAddressHost(host)
        return port == 22 ? "\(userPrefix)\(displayHost)" : "\(userPrefix)\(displayHost):\(port)"
    }

    public func normalized() -> SshJumpHost {
        SshJumpHost(
            id: id,
            name: blankToNull(name),
            host: trimmedRequired(host),
            port: min(max(port, 1), 65535),
            username: blankToNull(username),
            identityFile: blankToNull(identityFile),
            identityKeyId: identityKeyId,
            protectedPasswordRef: protectedPasswordRef,
            protectedPasswordBinding: protectedPasswordBinding,
            passwordRemoved: passwordRemoved,
            authMethod: authMethod,
            linkedServerId: blankToNull(linkedServerId),
            inheritIdentity: inheritIdentity,
            credentialSourceId: blankToNull(credentialSourceId),
            allowSecretFallback: allowSecretFallback,
            unknownFields: unknownFields
        )
    }

    public func copying(
        id: String? = nil,
        name: String?? = nil,
        host: String? = nil,
        port: Int? = nil,
        username: String?? = nil,
        identityFile: String?? = nil,
        identityKeyId: String?? = nil,
        protectedPasswordRef: String?? = nil,
        protectedPasswordBinding: String?? = nil,
        passwordRemoved: Bool? = nil,
        authMethod: AuthMethod?? = nil,
        linkedServerId: String?? = nil,
        inheritIdentity: Bool? = nil,
        credentialSourceId: String?? = nil,
        allowSecretFallback: Bool? = nil
    ) -> SshJumpHost {
        SshJumpHost(
            id: id ?? self.id,
            name: name ?? self.name,
            host: host ?? self.host,
            port: port ?? self.port,
            username: username ?? self.username,
            identityFile: identityFile ?? self.identityFile,
            identityKeyId: identityKeyId ?? self.identityKeyId,
            protectedPasswordRef: protectedPasswordRef ?? self.protectedPasswordRef,
            protectedPasswordBinding: protectedPasswordBinding ?? self.protectedPasswordBinding,
            passwordRemoved: passwordRemoved ?? self.passwordRemoved,
            authMethod: authMethod ?? self.authMethod,
            linkedServerId: linkedServerId ?? self.linkedServerId,
            inheritIdentity: inheritIdentity ?? self.inheritIdentity,
            credentialSourceId: credentialSourceId ?? self.credentialSourceId,
            allowSecretFallback: allowSecretFallback ?? self.allowSecretFallback,
            unknownFields: unknownFields
        )
    }

    public static func from(serverProfile profile: ServerProfile) -> SshJumpHost {
        SshJumpHost(
            name: profile.name,
            host: profile.host,
            port: profile.port,
            username: profile.username,
            identityFile: profile.identityFile,
            identityKeyId: profile.identityKeyId,
            protectedPasswordRef: profile.protectedPasswordRef,
            protectedPasswordBinding: profile.protectedPasswordBinding,
            passwordRemoved: profile.passwordRemoved,
            authMethod: profile.authMethod,
            linkedServerId: profile.id
        )
    }

    static let knownKeys: Set<String> = [
        "id", "name", "host", "port", "username", "identityFile", "identityKeyId", "identityKeyID",
        "protectedPasswordRef", "protectedPasswordBinding", "passwordRemoved", "authMethod",
        "linkedServerId", "inheritIdentity", "credentialSourceId", "allowSecretFallback",
    ]

    func jsonObject() -> [String: JSONValue] {
        var object = unknownFields
        object["id"] = .string(id)
        object["name"] = name.map(JSONValue.string) ?? .null
        object["host"] = .string(host)
        object["port"] = .int(port)
        object["username"] = username.map(JSONValue.string) ?? .null
        object["identityFile"] = identityFile.map(JSONValue.string) ?? .null
        object["identityKeyId"] = identityKeyId.map(JSONValue.string) ?? .null
        if passwordRemoved { object["passwordRemoved"] = .bool(true) }
        if let protectedPasswordRef { object["protectedPasswordRef"] = .string(protectedPasswordRef) }
        if let protectedPasswordBinding { object["protectedPasswordBinding"] = .string(protectedPasswordBinding) }
        object["authMethod"] = authMethod.map { JSONValue.string($0.rawValue) } ?? .null
        object["linkedServerId"] = linkedServerId.map(JSONValue.string) ?? .null
        if !inheritIdentity { object["inheritIdentity"] = .bool(false) }
        if let credentialSourceId { object["credentialSourceId"] = .string(credentialSourceId) }
        if !allowSecretFallback { object["allowSecretFallback"] = .bool(false) }
        return object
    }

    init(object: [String: JSONValue]) {
        id = object.stringValue("id") ?? Self.legacyID(object)
        name = object.stringValue("name")
        host = object.stringValue("host") ?? ""
        port = object.intValue("port", fallback: 22)
        username = object.stringValue("username")
        passwordRemoved = object.boolIsTrue("passwordRemoved")
        protectedPasswordRef = object.stringValue("protectedPasswordRef")
        protectedPasswordBinding = object.stringValue("protectedPasswordBinding")
        identityFile = object.stringValue("identityFile")
        identityKeyId = object.stringValue("identityKeyId") ?? object.stringValue("identityKeyID")
        authMethod = object.stringValue("authMethod").flatMap(AuthMethod.init(rawValue:))
        linkedServerId = object.stringValue("linkedServerId")
        inheritIdentity = object.boolValue("inheritIdentity", default: true)
        credentialSourceId = object.stringValue("credentialSourceId")
        allowSecretFallback = object.boolValue("allowSecretFallback", default: true)
        unknownFields = object.unknownFields(knownKeys: Self.knownKeys)
    }
}

extension SshJumpHost {
    /// The id the Flutter build gives a saved hop without one: UUID v5 (URL namespace) of the Dart `jsonEncode` of
    /// `[host, port ?? 22, username, linkedServerId]`, so the same hop keeps its id on every read.
    static func legacyID(_ object: [String: JSONValue]) -> String {
        func encode(_ value: JSONValue?) -> String {
            switch value {
            case nil, .null?: return "null"
            case let .bool(flag)?: return flag ? "true" : "false"
            case let .int(number)?: return String(number)
            case let .double(number)?: return number == number.rounded() && abs(number) < 1e21 ? String(format: "%.1f", number) : String(number)
            case let .string(text)?:
                var out = "\""
                for scalar in text.unicodeScalars {
                    switch scalar {
                    case "\"": out += "\\\""
                    case "\\": out += "\\\\"
                    case "\u{08}": out += "\\b"
                    case "\t": out += "\\t"
                    case "\n": out += "\\n"
                    case "\u{0C}": out += "\\f"
                    case "\r": out += "\\r"
                    default:
                        if scalar.value < 0x20 {
                            out += String(format: "\\u%04x", scalar.value)
                        } else {
                            out.unicodeScalars.append(scalar)
                        }
                    }
                }
                return out + "\""
            case .array?, .object?: return "null"
            }
        }
        let port = object["port"].flatMap { $0 == .null ? nil : $0 } ?? .int(22)
        let name = "[" + [encode(object["host"]), encode(port), encode(object["username"]),
                          encode(object["linkedServerId"])].joined(separator: ",") + "]"
        var namespace = Data([0x6b, 0xa7, 0xb8, 0x11, 0x9d, 0xad, 0x11, 0xd1, 0x80, 0xb4, 0x00, 0xc0, 0x4f, 0xd4, 0x30, 0xc8])
        namespace.append(Data(name.utf8))
        var bytes = Array(Insecure.SHA1.hash(data: namespace).prefix(16))
        bytes[6] = (bytes[6] & 0x0f) | 0x50
        bytes[8] = (bytes[8] & 0x3f) | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        let parts = [hex.prefix(8), hex.dropFirst(8).prefix(4), hex.dropFirst(12).prefix(4), hex.dropFirst(16).prefix(4),
                     hex.dropFirst(20)]
        return parts.joined(separator: "-")
    }
}

extension SshJumpHost: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(object: try container.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}

public struct ServerProfile: Equatable, Sendable {
    public var id: String
    public var name: String
    public var host: String
    public var port: Int
    public var username: String
    public var authMethod: AuthMethod
    public var identityFile: String?
    public var identityKeyId: String?
    public var protectedPasswordRef: String?
    public var protectedPasswordBinding: String?
    public var passwordRemoved: Bool
    public var workspacePath: String?
    public var jumpChain: [SshJumpHost]
    public var lastHopMode: LastHopMode
    public var moshSettings: MoshSettings?
    public var tmuxPrefix: String?
    public var tmuxControlCommand: String?
    public var colorTag: ServerColorTag
    public var unknownFields: [String: JSONValue]

    public init(
        id: String? = nil,
        name: String,
        host: String,
        port: Int,
        username: String,
        authMethod: AuthMethod = .password,
        identityFile: String? = nil,
        identityKeyId: String? = nil,
        protectedPasswordRef: String? = nil,
        protectedPasswordBinding: String? = nil,
        passwordRemoved: Bool = false,
        workspacePath: String? = nil,
        jumpChain: [SshJumpHost] = [],
        lastHopMode: LastHopMode = .proxyJump,
        moshSettings: MoshSettings? = nil,
        tmuxPrefix: String? = nil,
        tmuxControlCommand: String? = nil,
        colorTag: ServerColorTag = .automatic,
        unknownFields: [String: JSONValue] = [:]
    ) {
        self.id = id ?? newUUIDString()
        self.name = name
        self.host = host
        self.port = port
        self.username = username
        self.authMethod = authMethod
        self.identityFile = identityFile
        self.identityKeyId = identityKeyId
        self.protectedPasswordRef = protectedPasswordRef
        self.protectedPasswordBinding = protectedPasswordBinding
        self.passwordRemoved = passwordRemoved
        self.workspacePath = workspacePath
        self.jumpChain = jumpChain
        self.lastHopMode = lastHopMode
        self.moshSettings = moshSettings
        self.tmuxPrefix = tmuxPrefix
        self.tmuxControlCommand = tmuxControlCommand
        self.colorTag = colorTag
        self.unknownFields = unknownFields
    }

    public var usesJumpHostSsh: Bool {
        lastHopMode == .remoteSsh && !jumpChain.isEmpty
    }

    public var jumpHostTarget: JumpHostTarget? {
        guard usesJumpHostSsh, let jump = jumpChain.last else { return nil }
        let trimmedName = jump.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return JumpHostTarget(
            host: host,
            port: port,
            username: username,
            jumpName: trimmedName.isEmpty ? jump.host : trimmedName
        )
    }

    public var address: String {
        let displayHost = formatSshAddressHost(host)
        let userPrefix = username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "\(username)@"
        return port == 22 ? "\(userPrefix)\(displayHost)" : "\(userPrefix)\(displayHost):\(port)"
    }

    public func normalized() -> ServerProfile {
        copying(
            name: trimmedRequired(name),
            host: trimmedRequired(host),
            username: trimmedRequired(username),
            identityFile: .some(blankToNull(identityFile)),
            workspacePath: .some(blankToNull(workspacePath)),
            jumpChain: jumpChain.map { $0.normalized() }.filter { !$0.host.isEmpty },
            lastHopMode: jumpChain.isEmpty ? .proxyJump : lastHopMode,
            moshSettings: .some(moshSettings?.normalized()),
            tmuxPrefix: .some(blankToNull(tmuxPrefix)),
            tmuxControlCommand: .some(blankToNull(tmuxControlCommand))
        )
    }

    public func copying(
        id: String? = nil,
        name: String? = nil,
        host: String? = nil,
        port: Int? = nil,
        username: String? = nil,
        authMethod: AuthMethod? = nil,
        identityFile: String?? = nil,
        identityKeyId: String?? = nil,
        protectedPasswordRef: String?? = nil,
        protectedPasswordBinding: String?? = nil,
        passwordRemoved: Bool? = nil,
        workspacePath: String?? = nil,
        jumpChain: [SshJumpHost]? = nil,
        lastHopMode: LastHopMode? = nil,
        moshSettings: MoshSettings?? = nil,
        tmuxPrefix: String?? = nil,
        tmuxControlCommand: String?? = nil,
        colorTag: ServerColorTag? = nil
    ) -> ServerProfile {
        ServerProfile(
            id: id ?? self.id,
            name: name ?? self.name,
            host: host ?? self.host,
            port: port ?? self.port,
            username: username ?? self.username,
            authMethod: authMethod ?? self.authMethod,
            identityFile: identityFile ?? self.identityFile,
            identityKeyId: identityKeyId ?? self.identityKeyId,
            protectedPasswordRef: protectedPasswordRef ?? self.protectedPasswordRef,
            protectedPasswordBinding: protectedPasswordBinding ?? self.protectedPasswordBinding,
            passwordRemoved: passwordRemoved ?? self.passwordRemoved,
            workspacePath: workspacePath ?? self.workspacePath,
            jumpChain: jumpChain ?? self.jumpChain,
            lastHopMode: lastHopMode ?? self.lastHopMode,
            moshSettings: moshSettings ?? self.moshSettings,
            tmuxPrefix: tmuxPrefix ?? self.tmuxPrefix,
            tmuxControlCommand: tmuxControlCommand ?? self.tmuxControlCommand,
            colorTag: colorTag ?? self.colorTag,
            unknownFields: unknownFields
        )
    }

    static let knownKeys: Set<String> = [
        "id", "name", "host", "port", "username", "authMethod", "identityFile", "identityKeyId", "identityKeyID",
        "protectedPasswordRef", "protectedPasswordBinding", "passwordRemoved", "workspacePath", "jumpChain",
        "lastHopMode", "moshSettings", "tmuxPrefix", "tmuxControlCommand", "colorTag",
    ]

    func jsonObject() -> [String: JSONValue] {
        var object = unknownFields
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["host"] = .string(host)
        object["port"] = .int(port)
        object["username"] = .string(username)
        object["authMethod"] = .string(authMethod.rawValue)
        object["identityFile"] = identityFile.map(JSONValue.string) ?? .null
        object["identityKeyId"] = identityKeyId.map(JSONValue.string) ?? .null
        if passwordRemoved { object["passwordRemoved"] = .bool(true) }
        if let protectedPasswordRef { object["protectedPasswordRef"] = .string(protectedPasswordRef) }
        if let protectedPasswordBinding { object["protectedPasswordBinding"] = .string(protectedPasswordBinding) }
        object["workspacePath"] = workspacePath.map(JSONValue.string) ?? .null
        object["jumpChain"] = .array(jumpChain.map { JSONValue.object($0.jsonObject()) })
        object["lastHopMode"] = .string(lastHopMode.rawValue)
        object["moshSettings"] = moshSettings.map { JSONValue.object($0.jsonObject()) } ?? .null
        object["tmuxPrefix"] = tmuxPrefix.map(JSONValue.string) ?? .null
        object["tmuxControlCommand"] = tmuxControlCommand.map(JSONValue.string) ?? .null
        object["colorTag"] = .string(colorTag.rawValue)
        return object
    }

    init(object: [String: JSONValue]) {
        id = object.stringValue("id") ?? newUUIDString()
        name = object.stringValue("name") ?? ""
        host = object.stringValue("host") ?? ""
        port = object.intValue("port", fallback: 22)
        username = object.stringValue("username") ?? ""
        authMethod = AuthMethod.byName(object.stringValue("authMethod"))
        passwordRemoved = object.boolIsTrue("passwordRemoved")
        protectedPasswordRef = object.stringValue("protectedPasswordRef")
        protectedPasswordBinding = object.stringValue("protectedPasswordBinding")
        identityFile = object.stringValue("identityFile")
        identityKeyId = object.stringValue("identityKeyId") ?? object.stringValue("identityKeyID")
        workspacePath = object.stringValue("workspacePath")
        jumpChain = object.arrayField("jumpChain").compactMap { $0.objectValue }.map(SshJumpHost.init(object:))
        lastHopMode = LastHopMode.byName(object.stringValue("lastHopMode"))
        moshSettings = object.objectField("moshSettings").map(MoshSettings.init(object:))
        tmuxPrefix = object.stringValue("tmuxPrefix")
        tmuxControlCommand = object.stringValue("tmuxControlCommand")
        colorTag = ServerColorTag.byName(object.stringValue("colorTag"))
        unknownFields = object.unknownFields(knownKeys: Self.knownKeys)
    }
}

extension ServerProfile: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(object: try container.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}
