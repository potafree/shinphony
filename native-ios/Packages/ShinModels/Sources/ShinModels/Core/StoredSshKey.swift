import Foundation

public struct StoredSshKey: Equatable, Sendable {
    public var id: String
    public var name: String
    public var createdAt: Date
    public var comment: String?
    public var passphrase: Bool?
    public var unknownFields: [String: JSONValue]

    public init(id: String? = nil, name: String, createdAt: Date = Date(), comment: String? = nil, passphrase: Bool? = nil, unknownFields: [String: JSONValue] = [:]) {
        self.id = id ?? newUUIDString()
        self.name = name
        self.createdAt = createdAt
        self.comment = comment
        self.passphrase = passphrase
        self.unknownFields = unknownFields
    }

    public var hardwareBacked: Bool {
        id.hasPrefix("se-p256:")
    }

    static let knownKeys: Set<String> = ["id", "name", "createdAt", "comment", "passphrase"]

    func jsonObject() -> [String: JSONValue] {
        var object = unknownFields
        object["id"] = .string(id)
        object["name"] = .string(name)
        object["createdAt"] = .string(isoString(createdAt))
        object["comment"] = comment.map(JSONValue.string) ?? .null
        if let passphrase { object["passphrase"] = .bool(passphrase) }
        return object
    }

    /// Decodes from an already-parsed JSON object. Public so lexical parsers
    /// (`JSONValue(parsingJSON:)`, FU-391) can build keys without a Decoder container:
    /// a Shinterm `createdAt` fraction must reach `dateValue` as `.double`, not `.int`.
    public init(object: [String: JSONValue]) {
        id = object.stringValue("id") ?? newUUIDString()
        name = object.stringValue("name") ?? ""
        createdAt = object.dateValue("createdAt") ?? Date()
        comment = object.stringValue("comment")
        if case let .bool(value) = object["passphrase"] {
            passphrase = value
        } else {
            passphrase = nil
        }
        unknownFields = object.unknownFields(knownKeys: Self.knownKeys)
    }
}

extension StoredSshKey: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.init(object: try container.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(JSONValue.object(jsonObject()))
    }
}
