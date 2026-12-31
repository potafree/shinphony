import CryptoKit
import Foundation
import ShinModels

/// The notification preview level the Notification Service Extension applies (shared Keychain).
public enum NotificationPreview: String, CaseIterable, Sendable {
    case full
    case titleOnly = "title"
    case none
}

/// One entry of the hostRef map the extension and the widget resolve names through.
public struct PrivateNotificationHost: Equatable, Sendable {
    public var hostId: String
    public var name: String

    public init(hostId: String, name: String) {
        self.hostId = hostId
        self.name = name
    }
}

/// The shared-Keychain side (the Flutter build's `shinphony/private_notifications` channel). The app's
/// implementation is `SharedKeychainPrivacyPlatform`; no private key or plaintext ever crosses it.
public protocol PrivateNotificationPlatform: Sendable {
    /// Creates (or returns) the X25519 key for a host; the public key, base64url.
    func ensureKey(hostId: String) async throws -> String?
    func deleteKey(hostId: String) async throws -> Bool
    func preview() async throws -> String?
    func setPreview(_ value: String) async throws -> Bool
    func setHost(hostRef: String, hostId: String, name: String) async throws -> Bool
    /// The raw hostRef map; nil on a build without private notifications.
    func hostRefs() async throws -> [String: JSONValue]?
    func openSealed(hostRef: String, envelope: [String: JSONValue]) async throws -> [String: JSONValue]?
    func openRoute(hostId: String, route: [String: JSONValue], hostRef: String?) async throws -> [String: JSONValue]?
}

/// Phone-side notification privacy (port of lib/src/private_notifications.dart). Encryption has no switch; only the
/// preview level and the Live Activity's plaintext-lines choice are user choices. A missing platform is never fatal:
/// setup falls back to the plain notification path.
public struct PrivateNotifications: Sendable {
    public static let linesKey = "shinphony.liveActivityLines.v1"
    public static func appliedKey(_ hostId: String) -> String { "shinphony.liveActivityLines.applied.\(hostId)" }

    private let platform: (any PrivateNotificationPlatform)?
    private let preferences: any ExtensionPreferences

    public init(platform: (any PrivateNotificationPlatform)?, preferences: any ExtensionPreferences) {
        self.platform = platform
        self.preferences = preferences
    }

    /// The opaque name the relay sees: base64url(SHA-256("shinphony-hostref-v1" + profile)), first 22 characters.
    public static func hostRef(_ installationProfile: String) -> String {
        let digest = SHA256.hash(data: Data("shinphony-hostref-v1\(installationProfile)".utf8))
        return String(Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "").prefix(22))
    }


    public func preview() async -> NotificationPreview {
        guard let value = try? await platform?.preview() else { return .full }
        return NotificationPreview(rawValue: value) ?? .full
    }

    public func setPreview(_ value: NotificationPreview) async throws {
        guard let platform else { throw PrivateNotificationsError.unsupported }
        _ = try await platform.setPreview(value.rawValue)
    }


    public func liveActivityLines() async -> Bool {
        ((try? await preferences.bool(Self.linesKey)) ?? nil) ?? false
    }

    public func setLiveActivityLines(_ value: Bool) async throws {
        try await preferences.set(value, for: Self.linesKey)
    }

    /// True when the stored choice has not reached `hostId` yet.
    public func liveActivityLinesPending(_ hostId: String) async -> Bool {
        let wanted = await liveActivityLines()
        let applied = (try? await preferences.bool(Self.appliedKey(hostId))) ?? nil
        return applied != wanted
    }

    public func markLiveActivityLinesApplied(_ hostId: String, _ value: Bool) async {
        try? await preferences.set(value, for: Self.appliedKey(hostId))
    }


    /// The host's public key; nil when the platform has no support. Only the public key leaves the Keychain.
    public func ensureKey(_ hostId: String) async -> String? {
        guard let pub = try? await platform?.ensureKey(hostId: hostId),
              pub.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil else { return nil }
        return pub
    }

    /// Best effort; the map never leaves the phone.
    public func registerHost(hostRef: String, hostId: String, name: String) async {
        _ = try? await platform?.setHost(hostRef: hostRef, hostId: hostId, name: name)
    }

    /// The hostRef map, malformed entries dropped. Nil when the build has no private notifications at all, which
    /// differs from an empty map (nothing paired right now).
    public func hostRefs() async -> [String: PrivateNotificationHost]? {
        guard let platform, let raw = try? await platform.hostRefs() else { return nil }
        var hosts: [String: PrivateNotificationHost] = [:]
        for (ref, value) in raw where ref.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil {
            guard case let .object(entry) = value, case let .string(hostId)? = entry["hostId"],
                  hostId.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { continue }
            var name = ""
            if case let .string(text)? = entry["name"] { name = text }
            hosts[ref] = PrivateNotificationHost(hostId: hostId, name: name)
        }
        return hosts
    }

    /// Opens one sealed relay inventory with this phone's key for `hostRef`. Nil on any failure.
    public func openSealed(_ hostRef: String, envelope: [String: JSONValue]) async -> [String: JSONValue]? {
        guard let platform else { return nil }
        return (try? await platform.openSealed(hostRef: hostRef, envelope: envelope)) ?? nil
    }

    /// Opens the sealed pane route a private tap carries. Nil when it cannot be opened: the caller lists sessions.
    public func openRoute(_ hostId: String, route: [String: JSONValue], hostRef: String? = nil) async -> [String: JSONValue]? {
        guard let platform else { return nil }
        return (try? await platform.openRoute(hostId: hostId, route: route, hostRef: hostRef)) ?? nil
    }

    /// Revoking a pairing or deleting the server removes the key and its map entry. False when nothing was removed.
    public func deleteHost(_ hostId: String) async -> Bool {
        guard let platform else { return false }
        return (try? await platform.deleteKey(hostId: hostId)) ?? false
    }
}

public enum PrivateNotificationsError: Error, Equatable, Sendable {
    case unsupported
}
