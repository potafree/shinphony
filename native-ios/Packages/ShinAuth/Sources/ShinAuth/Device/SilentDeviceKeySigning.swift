import ShinKit

/// A device key store that can hand over a signing key without ever showing Face ID (M28).
public protocol SilentDeviceKeySigning: DeviceKeyStore {
    /// The authorised key when the open window already covers it, decided in the same step that hands it over. A
    /// closed window, an "Always ask" key or a busy confirmation answers `DeviceKeyWindow.closed` and shows nothing.
    func signingKeyWithoutPrompt(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey>
    /// Whether the key was made without Face ID (#723). Never prompts.
    func opensWithoutBiometry(_ id: DeviceKeyID) async -> Bool
}

extension SilentDeviceKeySigning {
    public func opensWithoutBiometry(_ id: DeviceKeyID) async -> Bool { false }
}

public enum DeviceKeyWindow {
    /// The reason of the failure a non-prompting call answers when using the key would need the user.
    public static let closedReason = "window_closed"

    public static var closed: AuthOutcome<DeviceSigningKey> {
        .failed(AuthFailure(.unavailable, reason: closedReason))
    }

    public static func isClosed<Value>(_ outcome: AuthOutcome<Value>) -> Bool {
        if case let .failed(failure) = outcome { return failure.reason == closedReason }
        return false
    }
}
