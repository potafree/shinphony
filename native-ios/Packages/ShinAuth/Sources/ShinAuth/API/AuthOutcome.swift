import ShinKit

/// The one public failure type of `ShinAuth`. Carries fixed identifiers and OS codes only: no secret, key material,
/// host, user or message text.
public struct AuthFailure: Error, Sendable, Hashable {
    public enum Category: Sendable, Hashable, CaseIterable {
        /// No Secure Enclave, no enrolled biometry or no passcode.
        case unavailable
        /// The stored key, public record or password is not there.
        case missing
        /// Another request of the same kind is running.
        case busy
        /// The Keychain refused a write, delete or read-back.
        case storage
        /// The identifier or the data to sign is malformed or too large.
        case invalidInput
    }

    public let category: Category
    /// Fixed snake_case identifier of the place that decided.
    public let reason: String
    public let systemCode: Int?
    /// Whether a system prompt (Face ID) was shown before this failure; nil where the place does not know (#735).
    public let prompted: Bool?

    public init(_ category: Category, reason: String, systemCode: Int? = nil, prompted: Bool? = nil) {
        self.category = category
        self.reason = reason
        self.systemCode = systemCode
        self.prompted = prompted
    }
}

/// The result of one `ShinAuth` operation. Cancelled and interrupted are kept apart from failed (architecture §4.1):
/// neither is shown as a failure nor retried automatically.
public enum AuthOutcome<Value: Sendable>: Sendable {
    case success(Value)
    /// The user dismissed the prompt, or the calling task was cancelled (`caller_cancelled`). `unlock` says what the
    /// device key decided before the prompt, when there was one.
    case cancelled(reason: String, unlock: UnlockFacts? = nil)
    /// The app left the foreground, the device locked or the confirmation expired before the result could be handed
    /// over.
    case interrupted(reason: String, unlock: UnlockFacts? = nil)
    case failed(AuthFailure)

    public var value: Value? {
        if case let .success(value) = self { return value }
        return nil
    }

    /// The local unlock category of a non-success outcome, for a `CredentialGate` caller.
    public var unlockOutcome: UnlockOutcome {
        switch self {
        case .success: .unlocked
        case .cancelled: .cancelled
        case .interrupted: .interrupted
        case .failed: .unavailable
        }
    }
}

extension AuthOutcome: Equatable where Value: Equatable {}
