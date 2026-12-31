/// What is known about the stored key when a host presents one that is not already trusted.
public enum HostKeyChange: Sendable, Hashable {
    /// No key is stored for this host and port.
    case firstSeen
    /// A different key of the same type is stored. The prompt must show this as a warning, not as a first connection.
    case replaces(previousFingerprint: String)
    /// The host is already trusted with a key of another type and now shows this one (#733). The prompt names the
    /// previously trusted type and fingerprint and asks for a fresh trust; there is no default-trust shortcut.
    case newType(previousAlgorithm: String, previousFingerprint: String)
}

/// The question put to the user during the SSH handshake, before any credential is sent.
public struct HostKeyQuestion: Sendable, Hashable {
    public let host: String
    public let port: Int
    public let hop: HopScope
    /// Key algorithm, e.g. `ssh-ed25519`.
    public let algorithm: String
    /// OpenSSH fingerprint, `SHA256:…`.
    public let fingerprint: String
    public let change: HostKeyChange

    public init(host: String, port: Int, hop: HopScope, algorithm: String, fingerprint: String, change: HostKeyChange) {
        self.host = host
        self.port = port
        self.hop = hop
        self.algorithm = algorithm
        self.fingerprint = fingerprint
        self.change = change
    }
}

/// The user's answer to a `HostKeyQuestion`.
public enum HostKeyDecision: Sendable, Hashable, CaseIterable {
    /// Store the key and continue.
    case trust
    /// Close the connection. Also the answer when the prompt is dismissed.
    case reject
}

/// Asks the user about a host key. Called only for an interactive intent, and only inside `UserWaitClock.userWait`.
/// A key that matches the stored one never reaches the prompt. A UI type implements it.
public protocol HostKeyPrompt: Sendable {
    func decide(_ question: HostKeyQuestion) async -> HostKeyDecision
}
