import Foundation
import ShinModels
import ShinStore

/// The few UserDefaults values this package reads and writes, by their Flutter key names (without the `flutter.`
/// prefix `shared_preferences` adds).
public protocol ExtensionPreferences: Sendable {
    func string(_ key: String) async throws -> String?
    func bool(_ key: String) async throws -> Bool?
    func set(_ value: String, for key: String) async throws
    func set(_ value: Bool, for key: String) async throws
    func remove(_ key: String) async throws
}

/// The Live Activity records (data_migration U21).
public enum LiveActivityKeys {
    /// The followed host and the app build that followed it: `{"hostId": …, "appBuild": …}`.
    public static let followed = "liveActivity.followed"
    /// The last start token this phone sent. One start token is issued per device, so the record is not per host.
    public static let sentToken = "liveActivity.autoStartToken"
    /// The per-host "Show automatically" opt-in, shared with the notifications page.
    public static func auto(_ hostId: String) -> String { "liveActivity.auto.\(hostId)" }
}

extension ExtensionPreferences {
    public func followedRecord() async throws -> String? { try await string(LiveActivityKeys.followed) }
    public func setFollowedRecord(_ value: String) async throws { try await set(value, for: LiveActivityKeys.followed) }
    public func sentStartToken() async throws -> String? { try await string(LiveActivityKeys.sentToken) }
}

/// In-memory preferences, for tests and previews.
public actor MemoryExtensionPreferences: ExtensionPreferences {
    private var strings: [String: String] = [:]
    private var bools: [String: Bool] = [:]

    public init() {}

    public func string(_ key: String) async throws -> String? { strings[key] }
    public func bool(_ key: String) async throws -> Bool? { bools[key] }
    public func set(_ value: String, for key: String) async throws { strings[key] = value }
    public func set(_ value: Bool, for key: String) async throws { bools[key] = value }

    public func remove(_ key: String) async throws {
        strings[key] = nil
        bools[key] = nil
    }

    public func reset() {
        strings = [:]
        bools = [:]
    }
}

public enum ExtensionPreferencesError: Error, Equatable, Sendable {
    case unknownKey(String)
}

/// The app's preferences over ShinStore's `DefaultsStore`: the Flutter build's keys and shapes, so either build
/// reads what the other wrote. Only the keys this package owns are accepted.
public actor DefaultsExtensionPreferences: ExtensionPreferences {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func string(_ key: String) async throws -> String? {
        switch key {
        case LiveActivityKeys.followed:
            guard let value = await store.read(DefaultsKeys.liveActivityFollowed).value else { return nil }
            let data = try JSONEncoder().encode(value)
            return String(data: data, encoding: .utf8)
        case LiveActivityKeys.sentToken:
            return await store.read(DefaultsKeys.liveActivityAutoStartToken).value
        default:
            throw ExtensionPreferencesError.unknownKey(key)
        }
    }

    public func bool(_ key: String) async throws -> Bool? {
        await store.read(try boolKey(key)).value
    }

    public func set(_ value: String, for key: String) async throws {
        switch key {
        case LiveActivityKeys.followed:
            let json = try JSONDecoder().decode(JSONValue.self, from: Data(value.utf8))
            try await store.write(json, to: DefaultsKeys.liveActivityFollowed, receipt: receipt)
        case LiveActivityKeys.sentToken:
            try await store.write(value, to: DefaultsKeys.liveActivityAutoStartToken, receipt: receipt)
        default:
            throw ExtensionPreferencesError.unknownKey(key)
        }
    }

    public func set(_ value: Bool, for key: String) async throws {
        try await store.write(value, to: try boolKey(key), receipt: receipt)
    }

    public func remove(_ key: String) async throws {
        switch key {
        case LiveActivityKeys.followed: try await store.remove(DefaultsKeys.liveActivityFollowed, receipt: receipt)
        case LiveActivityKeys.sentToken: try await store.remove(DefaultsKeys.liveActivityAutoStartToken, receipt: receipt)
        default: try await store.remove(try boolKey(key), receipt: receipt)
        }
    }

    private func boolKey(_ key: String) throws -> DefaultsKey<Bool> {
        if key == PrivateNotifications.linesKey { return DefaultsKeys.liveActivityLines }
        for (family, prefix) in [
            (DefaultsKeys.liveActivityAuto, LiveActivityKeys.auto("")),
            (DefaultsKeys.liveActivityLinesApplied, PrivateNotifications.appliedKey("")),
        ] where key.hasPrefix(prefix) && key.count > prefix.count {
            return family.key(String(key.dropFirst(prefix.count)))
        }
        throw ExtensionPreferencesError.unknownKey(key)
    }
}
