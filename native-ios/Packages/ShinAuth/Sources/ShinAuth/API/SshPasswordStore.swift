import Foundation

/// Identifier and binding of one protected SSH password. The binding ties the item to the connection it was saved
/// for (64 lowercase hex characters); a changed target reads nothing.
public struct ProtectedPasswordKey: Sendable, Hashable {
    public let id: String
    public let binding: String

    public init?(id: String, binding: String) {
        guard id.range(of: "^pw-bio:[a-fA-F0-9-]{36}$", options: .regularExpression) != nil,
              binding.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { return nil }
        self.id = id
        self.binding = binding
    }
}

/// SSH passwords kept in the Keychain behind `biometryCurrentSet`, read only through a Face ID gated query. There is
/// no fallback to ordinary storage and no reuse of a confirmation between requests.
public protocol ProtectedPasswordStore: Sendable {
    /// Saves a new item and reads it back through Face ID. Prompts. Cancelling the calling task, the app leaving the
    /// foreground or a user cancel is reported as `cancelled` or `interrupted`, never as success (M44).
    func save(_ password: String, for key: ProtectedPasswordKey) async -> AuthOutcome<Bool>

    /// Reads the password. Prompts every time.
    func read(_ key: ProtectedPasswordKey) async -> AuthOutcome<String>

    /// Deletes the item after any request still unwinding on the Keychain queue. Never prompts.
    func delete(_ key: ProtectedPasswordKey) async -> AuthOutcome<Bool>
}
