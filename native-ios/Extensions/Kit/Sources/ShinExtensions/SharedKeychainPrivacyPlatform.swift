import Foundation
import ShinModels
import ShinShared

/// The app's `PrivateNotificationPlatform`: `PrivateNotificationShared`, the same code and the same shared Keychain
/// access group the Notification Service Extension and the widget read (the Flutter build's
/// PrivateNotificationsPlugin, without the channel).
public struct SharedKeychainPrivacyPlatform: PrivateNotificationPlatform {
    public init() {}

    public func ensureKey(hostId: String) async throws -> String? {
        PrivateNotificationShared.ensureKey(hostId: hostId).map(PrivateNotificationShared.base64URL)
    }

    public func deleteKey(hostId: String) async throws -> Bool {
        PrivateNotificationShared.deleteKey(hostId: hostId)
    }

    public func preview() async throws -> String? { PrivateNotificationShared.preview() }

    public func setPreview(_ value: String) async throws -> Bool { PrivateNotificationShared.setPreview(value) }

    public func setHost(hostRef: String, hostId: String, name: String) async throws -> Bool {
        PrivateNotificationShared.setHost(hostRef: hostRef, hostId: hostId, name: name)
    }

    public func hostRefs() async throws -> [String: JSONValue]? {
        PrivateNotificationShared.hosts().mapValues {
            .object(["hostId": .string($0.hostId), "name": .string($0.name)])
        }
    }

    public func openSealed(hostRef: String, envelope: [String: JSONValue]) async throws -> [String: JSONValue]? {
        guard let opened = PrivateNotificationShared.open(Self.any(envelope), hostRef: hostRef) else { return nil }
        return Self.json(opened)
    }

    public func openRoute(hostId: String, route: [String: JSONValue], hostRef: String?) async throws -> [String: JSONValue]? {
        guard let opened = PrivateNotificationShared.openRoute(Self.any(route), hostId: hostId, hostRef: hostRef) else {
            return nil
        }
        return Self.json(opened)
    }

    static func any(_ value: [String: JSONValue]) -> [String: Any] {
        guard let data = try? JSONEncoder().encode(value),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return object
    }

    static func json(_ value: [String: Any]) -> [String: JSONValue]? {
        guard JSONSerialization.isValidJSONObject(value),
              let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode([String: JSONValue].self, from: data)
    }
}
