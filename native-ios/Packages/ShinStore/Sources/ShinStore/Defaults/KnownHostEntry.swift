import Foundation
import ShinModels

/// One trusted host key in `shinphony.knownHosts.v1` (U3), as `KnownHostEntry` in the Flutter app writes it.
public struct KnownHostEntry: Equatable, Sendable {
    public var host: String
    public var port: Int
    public var keyType: String
    public var fingerprint: String
    public var trustedAt: String
    public var unknownFields: [String: JSONValue]

    public init(host: String, port: Int = 22, keyType: String, fingerprint: String, trustedAt: String, unknownFields: [String: JSONValue] = [:]) {
        self.host = host
        self.port = port
        self.keyType = keyType
        self.fingerprint = fingerprint
        self.trustedAt = trustedAt
        self.unknownFields = unknownFields
    }

    static let knownFields: Set<String> = ["host", "port", "keyType", "fingerprint", "fingerprintSHA256", "trustedAt"]

    init?(json: [String: JSONValue]) {
        guard case let .string(host) = json["host"], !host.isEmpty else { return nil }
        let fingerprint: String
        if case let .string(value) = json["fingerprint"] {
            fingerprint = value
        } else if case let .string(value) = json["fingerprintSHA256"] {
            fingerprint = value
        } else {
            return nil
        }
        guard !fingerprint.isEmpty else { return nil }
        let port: Int
        switch json["port"] {
        case let .int(value): port = value
        case let .double(value) where value == value.rounded(): port = Int(value)
        case let .string(value): port = Int(value) ?? 22
        default: port = 22
        }
        let keyType: String
        if case let .string(value) = json["keyType"] { keyType = value } else { keyType = "" }
        let trustedAt: String
        if case let .string(value) = json["trustedAt"] { trustedAt = value } else { trustedAt = "" }
        self.init(
            host: host,
            port: port,
            keyType: keyType,
            fingerprint: fingerprint,
            trustedAt: trustedAt,
            unknownFields: json.filter { !Self.knownFields.contains($0.key) }
        )
    }

    var json: [String: JSONValue] {
        var fields = unknownFields
        fields["host"] = .string(host)
        fields["port"] = .int(port)
        fields["keyType"] = .string(keyType)
        fields["fingerprint"] = .string(fingerprint)
        fields["trustedAt"] = .string(trustedAt)
        return fields
    }

    static func entries(from list: [JSONValue]) -> [KnownHostEntry] {
        list.compactMap { item in
            guard case let .object(fields) = item else { return nil }
            return KnownHostEntry(json: fields)
        }
    }
}
