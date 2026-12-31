import Foundation
import ShinModels

/// K6 `ssh.pairing.pending.v1`: the journal of a pairing in progress (`ssh_pairing_client.dart`).
public struct PairingPendingRecord: KeychainJSONModel, Equatable {
    public var invitation: [String: JSONValue]
    public var keyId: String
    public var keySent: Bool
    public var keyMessage: [String: String]?
    public var unknownFields: [String: JSONValue]

    static let knownKeys: Set<String> = ["invitation", "keyId", "keySent", "keyMessage"]

    public init?(jsonObject object: [String: JSONValue]) {
        guard let invitation = object["invitation"]?.objectValue,
              case let .string(keyId) = object["keyId"],
              keyId.range(of: "^se-p256:[a-f0-9-]{36}$", options: .regularExpression) != nil
        else { return nil }
        self.invitation = invitation
        self.keyId = keyId
        keySent = object["keySent"] == .bool(true)
        switch object["keyMessage"] {
        case nil, .null?:
            keyMessage = nil
        case let .object(message)?:
            var strings: [String: String] = [:]
            for (key, value) in message {
                guard case let .string(text) = value else { return nil }
                strings[key] = text
            }
            keyMessage = strings
        default:
            return nil
        }
        unknownFields = object.filter { !Self.knownKeys.contains($0.key) }
    }

    public var jsonObject: [String: JSONValue] {
        var object = unknownFields
        object["invitation"] = .object(invitation)
        object["keyId"] = .string(keyId)
        object["keySent"] = .bool(keySent)
        object["keyMessage"] = keyMessage.map { .object($0.mapValues(JSONValue.string)) } ?? .null
        return object
    }
}

/// K12 `preview`: the notification preview level the notification extension reads (`PrivateNotificationShared`).
public struct NotifyPreviewRecord: KeychainJSONModel, Equatable {
    public static let levels: Set<String> = ["full", "title", "none"]

    public var level: String
    public var unknownFields: [String: JSONValue]

    public init?(jsonObject object: [String: JSONValue]) {
        guard case let .string(level) = object["level"], Self.levels.contains(level) else { return nil }
        self.level = level
        unknownFields = object.filter { $0.key != "level" }
    }

    public var jsonObject: [String: JSONValue] {
        var object = unknownFields
        object["level"] = .string(level)
        return object
    }
}

/// K12 `hostref.<ref>`: hostRef → host id and name.
public struct NotifyHostRecord: KeychainJSONModel, Equatable {
    public var hostId: String
    public var name: String
    public var unknownFields: [String: JSONValue]

    public init?(jsonObject object: [String: JSONValue]) {
        guard case let .string(hostId) = object["hostId"], case let .string(name) = object["name"] else { return nil }
        self.hostId = hostId
        self.name = name
        unknownFields = object.filter { $0.key != "hostId" && $0.key != "name" }
    }

    public var jsonObject: [String: JSONValue] {
        var object = unknownFields
        object["hostId"] = .string(hostId)
        object["name"] = .string(name)
        return object
    }
}

/// K13 `<activity id>`: Live Activity ↔ relay ticket binding (`TaskActivityManager`).
public struct ActivityBindingRecord: KeychainJSONModel, Equatable {
    public var id: String
    public var ticket: String
    public var prefix: String
    public var unknownFields: [String: JSONValue]

    static let knownKeys: Set<String> = ["id", "ticket", "prefix"]

    public init?(jsonObject object: [String: JSONValue]) {
        guard case let .string(id) = object["id"],
              case let .string(ticket) = object["ticket"],
              case let .string(prefix) = object["prefix"]
        else { return nil }
        self.id = id
        self.ticket = ticket
        self.prefix = prefix
        unknownFields = object.filter { !Self.knownKeys.contains($0.key) }
    }

    public var jsonObject: [String: JSONValue] {
        var object = unknownFields
        object["id"] = .string(id)
        object["ticket"] = .string(ticket)
        object["prefix"] = .string(prefix)
        return object
    }
}
