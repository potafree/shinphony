import ShinKit

/// The biometry this device offers.
public enum BiometryKind: String, Sendable, Hashable, CaseIterable {
    case none
    case faceID
    case touchID
    case opticID
}

/// The plain Face ID call (Settings › Security gate): biometrics with the device passcode as fallback. Answers only
/// yes or no; no key material is involved.
public protocol DeviceAuthenticator: Sendable {
    /// Never prompts.
    func biometryKind() async -> BiometryKind

    /// Prompts. `.unlocked`, `.cancelled` or `.unavailable`; `.interrupted` when the calling task is cancelled.
    func authenticate(reason: String) async -> UnlockOutcome
}
