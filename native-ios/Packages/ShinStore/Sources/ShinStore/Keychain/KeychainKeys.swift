import Foundation
import ShinModels

/// How a keychain value is stored: UTF-8 text, or UTF-8 JSON of a given top-level shape.
public struct KeychainCodec<Value: Sendable>: Sendable {
    let decode: @Sendable (Data) -> MigrationRead<Value>
    let encode: @Sendable (Value) throws -> Data

    public static var utf8: KeychainCodec<String> {
        KeychainCodec<String>(
            decode: { data in
                guard let text = String(data: data, encoding: .utf8) else { return .unreadable(.wrongType(expected: .string)) }
                return .ok(text)
            },
            encode: { Data($0.utf8) }
        )
    }

    public static func json<Model: KeychainJSONModel>(_ type: Model.Type) -> KeychainCodec<Model> {
        KeychainCodec<Model>(
            decode: { data in
                guard String(data: data, encoding: .utf8) != nil else { return .unreadable(.wrongType(expected: .string)) }
                guard !data.isEmpty else { return .unreadable(.empty) }
                guard let object = try? JSONDecoder().decode(JSONValue.self, from: data).objectValue,
                      let model = Model(jsonObject: object)
                else { return .unreadable(.malformed) }
                return .ok(model)
            },
            encode: { model in try JSONEncoder.keychain.encode(JSONValue.object(model.jsonObject)) }
        )
    }
}

/// A JSON object stored in one keychain item. Unknown fields survive a write-back.
public protocol KeychainJSONModel: Sendable {
    init?(jsonObject: [String: JSONValue])
    var jsonObject: [String: JSONValue] { get }
}

extension JSONEncoder {
    static var keychain: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

/// A typed keychain item with the accessibility it is created with.
public struct KeychainKey<Value: Sendable>: Sendable {
    public let group: String
    public let id: KeychainItemID
    public let accessibility: KeychainAccessibility
    let codec: KeychainCodec<Value>

    public init(_ group: String, _ id: KeychainItemID, _ accessibility: KeychainAccessibility, _ codec: KeychainCodec<Value>) {
        self.group = group
        self.id = id
        self.accessibility = accessibility
        self.codec = codec
    }
}

/// The keychain items of data_migration.md §3, under their original services and accounts.
public enum KeychainKeys {
    public static let secureStorageService = "flutter_secure_storage_service"
    public static let legacyServerCredentialService = "com.shinterm.server-credential"
    public static let legacySshKeyService = "com.shinterm.ssh-key"
    public static let notifyE2EService = "shinphony.notify.e2e"
    public static let notifyMetaService = "shinphony.notify.meta"
    public static let activityService = "net.potafree.shinphony.activity"

    /// K13's service under the bundle that owns the items: the spike build keeps its own
    /// (`net.potafree.shinphony.spike.activity`) and the formal bundle id is exactly K13.
    public static func activityService(bundleIdentifier: String) -> String { bundleIdentifier + ".activity" }

    static func secure(_ group: String, _ account: String, _ accessibility: KeychainAccessibility) -> KeychainKey<String> {
        KeychainKey(group, KeychainItemID(service: secureStorageService, account: account), accessibility, .utf8)
    }

    public static func serverPassword(_ serverId: String) -> KeychainKey<String> {
        secure("K1", "server.password.\(serverId)", .whenUnlockedThisDeviceOnly)
    }

    public static func privateKey(_ keyId: String) -> KeychainKey<String> {
        secure("K2", "ssh.key.private.\(keyId)", .whenUnlockedThisDeviceOnly)
    }

    public static func routeSecret(_ slot: String) -> KeychainKey<String> {
        secure("K3", "server.password.\(slot)", .whenUnlockedThisDeviceOnly)
    }

    public static func notificationOwner(lane: String) -> KeychainKey<String> {
        secure("K4", "shinphony.taskNotifications.\(lane).owner.v1", .whenUnlockedThisDeviceOnly)
    }

    public static let phoneTagSecret = secure("K5", "shinphony.phoneTag.secret.v1", .afterFirstUnlockThisDeviceOnly)

    public static let pairingPending = KeychainKey(
        "K6",
        KeychainItemID(service: secureStorageService, account: "ssh.pairing.pending.v1"),
        .whenUnlockedThisDeviceOnly,
        .json(PairingPendingRecord.self)
    )

    public static func voiceKey(provider: String) -> KeychainKey<String> {
        secure("K7", "voice_key.\(provider)", .afterFirstUnlockThisDeviceOnly)
    }

    public static let notifyPreview = KeychainKey(
        "K12",
        KeychainItemID(service: notifyMetaService, account: "preview", group: .shared),
        .afterFirstUnlockThisDeviceOnly,
        .json(NotifyPreviewRecord.self)
    )

    public static func notifyHostRef(_ ref: String) -> KeychainKey<NotifyHostRecord> {
        KeychainKey(
            "K12",
            KeychainItemID(service: notifyMetaService, account: "hostref.\(ref)", group: .shared),
            .afterFirstUnlockThisDeviceOnly,
            .json(NotifyHostRecord.self)
        )
    }

    public static func activity(_ activityId: String) -> KeychainKey<ActivityBindingRecord> {
        KeychainKey(
            "K13",
            KeychainItemID(service: activityService, account: activityId),
            .afterFirstUnlockThisDeviceOnly,
            .json(ActivityBindingRecord.self)
        )
    }

    static func legacyServerPassword(_ serverId: String) -> KeychainItemID {
        KeychainItemID(service: legacyServerCredentialService, account: serverId)
    }

    static func legacyPrivateKey(_ keyId: String) -> KeychainItemID {
        KeychainItemID(service: legacySshKeyService, account: keyId)
    }
}
