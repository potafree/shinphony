/// How a device-key revocation ended.
public enum RevocationOutcome: Sendable, Hashable, CaseIterable {
    /// The key was removed from the computer and from this device.
    case revoked
    /// There was no device key for this computer.
    case nothingToRevoke
    /// The computer could not be reached; the key is still authorized there and the user was told.
    case unreachable
    /// The user backed out. Nothing changed, and the caller does not delete the computer.
    case cancelled
}

/// Entry point into device-key revocation, used by delete-computer. `ShinPairing` and the settings flow implement it.
public protocol RevocationEntry: Sendable {
    /// Whether a device key exists for the computer. Never prompts. Delete-computer treats `unknown` like `yes`.
    func hasDeviceKey(serverID: String) async -> Tri

    /// Runs the revocation flow for the computer, including its confirmation UI.
    func revoke(serverID: String) async -> RevocationOutcome
}
