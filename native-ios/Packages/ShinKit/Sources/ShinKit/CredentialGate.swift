/// One credential that may need the user before it can be used.
public struct UnlockRequest: Sendable, Hashable {
    /// Stable identifier of the stored credential (device key or protected password). Never the secret itself.
    public let credentialID: String
    public let hop: HopScope

    public init(credentialID: String, hop: HopScope) {
        self.credentialID = credentialID
        self.hop = hop
    }
}

/// Result of a local unlock. These are local categories: none of them means the server refused anything (M52).
public enum UnlockOutcome: Sendable, Hashable, CaseIterable {
    case unlocked
    /// The user dismissed the prompt. Not a failure; retried only when the user asks.
    case cancelled
    /// No usable biometry or passcode, or the protected item is gone.
    case unavailable
    /// The app left the foreground while the prompt was up.
    case interrupted
}

/// The one place that asks the user to unlock a credential (Face ID, passcode). `ShinAuth` implements it; the connect
/// path calls it. Tests use `ShinKitTesting.CountingCredentialGate`.
public protocol CredentialGate: Sendable {
    /// Whether using the credential now would need the user. Never prompts and never touches the protected item.
    /// Callers treat `unknown` like `yes` for a silent intent.
    func needsUser(_ request: UnlockRequest) async -> Tri

    /// Asks the user to unlock the credential. May show a system prompt, so only an interactive intent calls it.
    func unlock(_ request: UnlockRequest) async -> UnlockOutcome
}
