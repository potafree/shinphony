import Foundation
import ShinModels

/// One authenticated pairing message: base64url JSON payload, its MAC and, for a key grant, the device key's proof.
public struct PairMessage: Equatable, Sendable {
    public let payload: String
    public let mac: String
    public var proof: String?

    public init(payload: String, mac: String, proof: String? = nil) {
        self.payload = payload
        self.mac = mac
        self.proof = proof
    }

    /// Unknown fields are ignored; `nil` without a string `payload` and `mac`.
    public init?(json: [String: JSONValue]) {
        guard case let .string(payload)? = json["payload"], case let .string(mac)? = json["mac"] else { return nil }
        var proof: String?
        if case let .string(value)? = json["proof"] { proof = value }
        self.init(payload: payload, mac: mac, proof: proof)
    }

    public var json: [String: JSONValue] {
        var object: [String: JSONValue] = ["payload": .string(payload), "mac": .string(mac)]
        if let proof { object["proof"] = .string(proof) }
        return object
    }
}

/// A v1 SSH pairing invitation (`shinphony-ssh-pair-v1`). The secret stays on the two clients; relay capabilities
/// derived from it only authorise mailbox transport and cannot authenticate a key or a host.
public struct SshPairInvitation: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public enum Mode: String, Equatable, Sendable {
        case qr
        case command
    }

    public enum Role: String, Sendable {
        case phone
        case host
    }

    public static let version = 1
    static let maximumText = 4096
    static let maximumLifetimeMs: Int64 = 310_000
    static let commandLifetimeMs: Int64 = 5 * 60 * 1000
    static let maximumPayload = 1400

    public let id: String
    let secret: String
    public let expires: Int64
    public let mode: Mode
    public let helloHash: String?

    init(id: String, secret: String, expires: Int64, mode: Mode, helloHash: String? = nil) {
        self.id = id
        self.secret = secret
        self.expires = expires
        self.mode = mode
        self.helloHash = helloHash
    }

    /// A fresh invitation this phone creates for the `curl … | sh` command path, valid for five minutes.
    public static func command(nowMilliseconds: Int64) -> SshPairInvitation {
        func random(_ count: Int) -> String {
            var generator = SystemRandomNumberGenerator()
            return PairEncoding.base64((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        }
        return SshPairInvitation(id: random(16), secret: random(32), expires: nowMilliseconds + commandLifetimeMs, mode: .command)
    }

    /// Parses a scanned or pasted invitation, raw JSON or a `shinphony://ssh-pair#<base64url JSON>` link. Errors never
    /// carry the input.
    public static func parse(_ text: String, nowMilliseconds: Int64) throws -> SshPairInvitation {
        guard text.utf16.count <= maximumText else { throw PairingError.invalidInvitation(.tooLong) }
        var json = text
        if text.hasPrefix("shinphony://") {
            json = try linkPayload(text)
        }
        guard case let .object(value)? = PairJSON.parse(json) else { throw PairingError.invalidInvitation(.malformed) }
        let allowed: Set<String> = ["v", "id", "secret", "expires", "mode", "helloHash"]
        guard value.keys.allSatisfy(allowed.contains) else { throw PairingError.invalidInvitation(.unknownField) }
        guard value["v"] == .int(version) else { throw PairingError.invalidInvitation(.unsupportedVersion) }
        guard case let .string(id)? = value["id"], case let .string(secret)? = value["secret"],
              case let .int(expiresValue)? = value["expires"], case let .string(modeText)? = value["mode"],
              let mode = Mode(rawValue: modeText)
        else { throw PairingError.invalidInvitation(.badField) }
        let expires = Int64(expiresValue)
        guard expires > nowMilliseconds else { throw PairingError.invalidInvitation(.expired) }
        guard expires <= nowMilliseconds + maximumLifetimeMs else { throw PairingError.invalidInvitation(.expiryTooFar) }
        guard PairEncoding.decode(id, limit: 22)?.count == 16, PairEncoding.decode(secret, limit: 43)?.count == 32 else {
            throw PairingError.invalidInvitation(.badEncoding)
        }
        var helloHash: String?
        if mode == .qr {
            guard case let .string(hash)? = value["helloHash"] else { throw PairingError.invalidInvitation(.missingHelloHash) }
            guard PairEncoding.decode(hash, limit: 43)?.count == 32 else { throw PairingError.invalidInvitation(.badEncoding) }
            helloHash = hash
        }
        return SshPairInvitation(id: id, secret: secret, expires: expires, mode: mode, helloHash: helloHash)
    }

    private static func linkPayload(_ text: String) throws -> String {
        guard let url = URLComponents(string: text), url.scheme == "shinphony", url.host == "ssh-pair",
              url.path.isEmpty, url.query == nil, url.user == nil, url.password == nil, url.port == nil,
              let fragment = url.percentEncodedFragment,
              let bytes = PairEncoding.decode(fragment, limit: 3000),
              let json = String(bytes: bytes, encoding: .utf8)
        else { throw PairingError.invalidInvitation(.badLink) }
        return json
    }

    var jsonObject: [String: JSONValue] {
        var object: [String: JSONValue] = ["v": .int(Self.version), "id": .string(id), "secret": .string(secret),
                                           "expires": .int(Int(expires)), "mode": .string(mode.rawValue)]
        if let helloHash { object["helloHash"] = .string(helloHash) }
        return object
    }

    private func mac(_ message: String) -> [UInt8] {
        PairEncoding.hmac(key: PairEncoding.decode(secret, limit: 43) ?? [], message)
    }

    /// The relay capability for `role`: `base64url(HMAC(secret, "Shinphony-SSH-Transport-v1\0id\0role"))`.
    public func auth(_ role: Role) -> String {
        PairEncoding.base64(mac("Shinphony-SSH-Transport-v1\u{0}\(id)\u{0}\(role.rawValue)"))
    }

    public func seal(_ kind: String, _ values: [JSONValue]) throws -> PairMessage {
        let text = PairJSON.encode(.array([.string("shinphony-ssh-pair-v1"), .string(kind), .string(id)] + values))
        let payload = PairEncoding.base64(Array(text.utf8))
        guard payload.count <= Self.maximumPayload else { throw PairingError.messageTooLong }
        return PairMessage(payload: payload, mac: PairEncoding.base64(mac("Shinphony-SSH-Pair-MAC-v1\u{0}\(payload)")))
    }

    /// Verifies the MAC, then the kind and invitation id; returns the values after them.
    public func open(_ message: PairMessage, kind: String) throws -> [JSONValue] {
        guard let mac = PairEncoding.decode(message.mac, limit: 43),
              PairEncoding.constantTimeEqual(mac, self.mac("Shinphony-SSH-Pair-MAC-v1\u{0}\(message.payload)"))
        else { throw PairingError.authenticationFailed }
        guard let bytes = PairEncoding.decode(message.payload, limit: Self.maximumPayload),
              let text = String(bytes: bytes, encoding: .utf8),
              case let .array(values)? = PairJSON.parse(text)
        else { throw PairingError.messageMismatch }
        guard values.count >= 3, values[0] == .string("shinphony-ssh-pair-v1"), values[1] == .string(kind), values[2] == .string(id) else {
            throw PairingError.messageMismatch
        }
        return Array(values.dropFirst(3))
    }

    /// The six-digit code both screens show.
    public func sas(hello: PairMessage, key: PairMessage) -> String {
        let bytes = mac("Shinphony-SSH-SAS-v1\u{0}\(hello.payload)\u{0}\(key.payload)")
        let value = bytes.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let code = String(value % 1_000_000)
        return String(repeating: "0", count: 6 - code.count) + code
    }

    public var description: String {
        "SshPairInvitation(id: \(id), mode: \(mode.rawValue), expires: \(expires), secret: <redacted>)"
    }

    public var debugDescription: String { description }

    public var customMirror: Mirror {
        Mirror(self, children: ["id": id, "mode": mode, "expires": expires, "helloHash": helloHash as Any], displayStyle: .struct)
    }
}
