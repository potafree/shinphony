import Foundation
import ShinKit

/// A host key as a hop presented it during the handshake.
public struct PresentedHostKey: Sendable, Hashable {
    /// Key algorithm, e.g. `ssh-ed25519`.
    public let algorithm: String
    /// OpenSSH fingerprint, `SHA256:…`.
    public let fingerprint: String

    public init(algorithm: String, fingerprint: String) {
        self.algorithm = algorithm
        self.fingerprint = fingerprint
    }
}

/// The answer about a presented host key.
public enum HostKeyVerdict: Sendable, Hashable {
    case trusted
    /// The key needs a person's decision and the caller may not ask (silent intent).
    case needsUser
    /// Not trusted; `cause` is `.hostKeyChanged` or `.hostKeyUntrusted`.
    case rejected(ConnectCause)
}

/// Decides about each hop's host key before anything is sent to that hop. `ShinConnect/Trust` implements it.
public protocol HopHostKeys: Sendable {
    /// Called once per hop that this device signs in to, in chain order. May prompt only for an interactive intent.
    func verify(_ key: PresentedHostKey, for hop: Hop) async -> HostKeyVerdict
    /// The key types already trusted for this hop, most wanted first. The dial asks the server for them before its
    /// other host-key algorithms, so a host with several host keys shows the one that was trusted (#728).
    func hostKeyAlgorithms(for hop: Hop) async -> [String]
}

/// Secret material for one hop. Lives only for the sign-in of that hop.
public enum HopSecret: Sendable {
    case password(String)
    case privateKey(pem: String, passphrase: String?)
    /// A key whose signing stays on this device (Secure Enclave); the SSH layer asks for a signer by this id.
    case deviceKey(keyID: String)
    /// A device key already authorised for this connect (Face ID asked, or the open window reused) by the secrets
    /// provider with the ensure's intent (#735). `signer` is the SSH layer's signer (`SSHSigner`); it lives only for
    /// this sign-in.
    case signer(keyID: String, signer: any AnyObject & Sendable)
}

/// Why a stored credential could not be used, in fixed codes and numbers only (TR4): which producer failed
/// (`device_key`, `imported_key`), its reason code, the Security/LocalAuthentication status, and whether a prompt was
/// shown. Recorded with `connect.ssh_failed` so a user trace names the cause (#735).
public struct CredentialFailureDetail: Sendable, Hashable {
    public let source: String
    public let reason: String
    public let status: Int?
    public let prompted: Bool?

    public init(source: String, reason: String, status: Int? = nil, prompted: Bool? = nil) {
        self.source = Self.code(source)
        self.reason = Self.code(reason)
        self.status = status
        self.prompted = prompted
    }

    /// A fixed snake_case code, or `other` for anything that is not one (never an id or a secret).
    static func code(_ value: String) -> String {
        let allowed = value.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 95 }
        return !value.isEmpty && value.count <= 40 && allowed ? value : "other"
    }
}

/// The answer of `HopSecrets.secret(for:)`.
public enum SecretLookup: Sendable {
    case ready(HopSecret)
    /// The secret is protected and the caller may not prompt (silent intent).
    case needsUser
    /// The person dismissed the unlock. Not a failure.
    case cancelled
    /// A local failure; `cause` is local (`unlock…`, `passwordUnavailable`, `keyUnavailable`).
    case failed(ConnectCause)
    /// `failed`, with what failed and why (#735).
    case unusable(ConnectCause, CredentialFailureDetail)
}

/// Hands out the secret of one hop. Asked only for `hop.credential`, only after that hop's host key was trusted, so a
/// protected read never happens for an unverified host and a target's secret never reaches a jump host.
public protocol HopSecrets: Sendable {
    func secret(for hop: Hop) async -> SecretLookup
}

/// How one `ChainConnector.connect` ended. The three outcomes that are not success stay apart.
public enum ChainOutcome: Sendable {
    case connected(any ChainConnection)
    /// A host key or secret of `HopScope` needs the person; nothing was prompted.
    case needsUser(HopScope)
    /// The caller or the person stopped it. Not a failure, never retried automatically.
    case cancelled
    case failed(ConnectFailure)
}

/// Dials a `ConnectionPlan` hop by hop: host key first, then that hop's own secret, then the next hop through it.
public protocol ChainConnector: Sendable {
    func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) async -> ChainOutcome
}

/// A terminal for `ChainConnection.openShell`.
public struct ShellRequest: Sendable, Hashable {
    public let term: String
    public let columns: Int
    public let rows: Int
    /// Run instead of the login shell, quoted for the target's shell by the connection.
    public let startupCommand: String?

    public init(term: String = "xterm-256color", columns: Int = 80, rows: Int = 24, startupCommand: String? = nil) {
        self.term = term
        self.columns = columns
        self.rows = rows
        self.startupCommand = startupCommand
    }
}

/// A signed-in chain. Every call throws `ConnectFailure` (stage `.channel` or `.sftp`) or `CancellationError`.
public protocol ChainConnection: Sendable {
    var plan: ConnectionPlan { get }
    /// An interactive shell on the target with a PTY.
    func openShell(_ request: ShellRequest) async throws -> any ByteChannel
    /// One command on the target without a PTY.
    func exec(_ command: String) async throws -> any ByteChannel
    /// One TCP stream to `host:port` as the target resolves and dials it.
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel
    /// The target's SFTP subsystem as a byte stream.
    func openSFTPStream() async throws -> any ByteChannel
    /// The address the target's own SSH socket is connected to (`getpeername`); nil for ProxyJump chains, fakes and
    /// closed connections. Remote Screen aims its UDP fast path here. Default nil.
    var peerAddress: HopPeerAddress? { get async }
    /// Closes every hop, target first.
    func close() async
}

public extension ChainConnection {
    var peerAddress: HopPeerAddress? { get async { nil } }
}

/// A byte stream in both directions with a separate error stream (stderr). `output` and `errors` each end on their
/// own; `errors` is never cut off because `output` ended (M67).
public protocol ByteChannel: Sendable {
    var output: AsyncThrowingStream<Data, any Error> { get }
    var errors: AsyncThrowingStream<Data, any Error> { get }
    func write(_ data: Data) async throws
    func resize(columns: Int, rows: Int) async throws
    /// Sends EOF; the far end's reads end.
    func closeInput() async
    /// Waits until the channel closed; nil when the far end sent no status.
    func exitStatus() async -> Int32?
    /// Tears the channel down in both directions.
    func close() async
}


/// A signed-in chain whose last hop can open the SFTP subsystem or a local port forward for the workspace tools.
/// The concrete SSH objects are returned erased, so this module does not depend on ShinSSH (UI packages depend on
/// this module and must not reach its binary targets).
public enum ChainToolError: Error, Equatable, Sendable {
    case unavailable
}

public protocol ChainToolConnection: Sendable {
    func openSFTPClientObject() async throws -> any Sendable
    func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable
}

public extension HopSession {
    func openSFTPClientObject() async throws -> any Sendable { throw ChainToolError.unavailable }
    func openLocalForwardObject(remoteHost: String, remotePort: UInt16, localPort: UInt16) async throws -> any Sendable {
        throw ChainToolError.unavailable
    }
}
