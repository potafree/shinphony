import Foundation

/// APNs device tokens as the Flutter build sends them: lowercase hex, two digits per byte.
public enum APNsToken {
    public static func hex(_ token: Data) -> String { token.map { String(format: "%02x", $0) }.joined() }
}

/// `UNAuthorizationStatus` in the Flutter build's strings, plus `unsupported` where there is no push platform.
public enum PushAuthorization: String, Sendable, CaseIterable {
    case notDetermined, denied, authorized, provisional, ephemeral, unknown, unsupported
}

/// What the settings page reads. Permission is not registration: only a token without an error is `registered`.
/// The token is handed to the caller only; it never appears in this value's description.
public struct PushStatus: Equatable, Sendable, CustomStringConvertible {
    public let authorization: PushAuthorization
    public let deviceToken: String?
    public let registrationError: String?

    public init(authorization: PushAuthorization, deviceToken: String? = nil, registrationError: String? = nil) {
        self.authorization = authorization
        self.deviceToken = deviceToken
        self.registrationError = registrationError
    }

    public var registered: Bool { deviceToken != nil && registrationError == nil }
    public var description: String {
        "PushStatus(authorization: \(authorization.rawValue), registered: \(registered), error: \(registrationError ?? "none"))"
    }
}

extension PushStatus: CustomDebugStringConvertible, CustomReflectable {
    public var debugDescription: String { description }
    public var customMirror: Mirror {
        Mirror(self, children: ["authorization": authorization, "registered": registered,
                                "registrationError": registrationError as Any])
    }
}

/// The system calls the app makes (UNUserNotificationCenter + UIApplication); the app supplies it, tests fake it.
public protocol PushPlatform: Sendable {
    func authorization() async -> PushAuthorization
    /// Asks for alert, sound and badge permission. Throws when the request itself failed.
    func requestAuthorization() async throws -> Bool
    func registerForRemoteNotifications() async
}

public enum PushRegistrationError: Error, Equatable, Sendable {
    /// The permission request failed (the Flutter build's `permission_failed`).
    case permissionFailed
}

/// The APNs side the app delegate drives: permission on an explicit user action, the token callbacks, and a
/// re-registration with the relay whenever the token changes.
public actor PushRegistration {
    private let platform: (any PushPlatform)?
    private let tokenChanged: @Sendable (String) async -> Void
    private var deviceToken: String?
    private var registrationError: String?
    /// The last token handed to `tokenChanged`, kept across a failure so the same token is not sent twice.
    private var announcedToken: String?

    public init(platform: (any PushPlatform)?, tokenChanged: @escaping @Sendable (String) async -> Void = { _ in }) {
        self.platform = platform
        self.tokenChanged = tokenChanged
    }

    /// Call only from an explicit user action. True means permission, not delivery.
    public func requestRegistration() async throws -> Bool {
        guard let platform else { return false }
        let granted: Bool
        do {
            granted = try await platform.requestAuthorization()
        } catch {
            throw PushRegistrationError.permissionFailed
        }
        if granted {
            registrationError = nil
            await platform.registerForRemoteNotifications()
        }
        return granted
    }

    public func status() async -> PushStatus {
        guard let platform else { return PushStatus(authorization: .unsupported) }
        return PushStatus(authorization: await platform.authorization(), deviceToken: deviceToken,
                          registrationError: registrationError)
    }

    /// `application(_:didRegisterForRemoteNotificationsWithDeviceToken:)`. A token that differs from the last one
    /// re-registers with the relay through `tokenChanged`.
    public func didRegister(deviceToken token: Data) async {
        let hex = APNsToken.hex(token)
        deviceToken = hex
        registrationError = nil
        guard hex != announcedToken else { return }
        announcedToken = hex
        await tokenChanged(hex)
    }

    /// `application(_:didFailToRegisterForRemoteNotificationsWithError:)`.
    public func didFailToRegister() {
        deviceToken = nil
        registrationError = "registration_failed"
    }
}
