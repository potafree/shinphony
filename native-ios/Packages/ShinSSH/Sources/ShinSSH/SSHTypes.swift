import CryptoKit
import Foundation

/// Connection settings for one `SSHSession`.
public struct SSHConfiguration: Sendable {
    public var host: String
    public var port: UInt16
    /// Bound for TCP connect + SSH handshake + host-key fetch. `nil` = no bound
    /// (cancellation still works).
    public var connectTimeout: Duration?
    /// Interval for `keepalive@libssh2.org` global requests once connected.
    /// `nil` turns keepalive off.
    public var keepaliveInterval: Duration?
    /// Host-key types already trusted for this host (e.g. `ssh-ed25519`), most wanted first. They are offered
    /// ahead of libssh2's own order, so a server with several host keys shows the one that was trusted (#728).
    public var hostKeyAlgorithms: [String]
    /// When set, replaces `keepaliveInterval` and the default TCP keepalive once connected.
    public var liveness: SSHLivenessPolicy?

    public init(host: String, port: UInt16 = 22,
                connectTimeout: Duration? = .seconds(15),
                keepaliveInterval: Duration? = .seconds(30),
                hostKeyAlgorithms: [String] = []) {
        self.host = host
        self.port = port
        self.connectTimeout = connectTimeout
        self.keepaliveInterval = keepaliveInterval
        self.hostKeyAlgorithms = hostKeyAlgorithms
    }

    /// The `LIBSSH2_METHOD_HOSTKEY` list for `preferring`: the methods of those key types first (in that order), then
    /// every other supported method in libssh2's order. nil keeps libssh2's order (no known or supported type).
    /// An RSA key (`ssh-rsa`, or a stored `rsa-sha2-*` signature method) prefers all RSA methods in libssh2's order.
    static func hostKeyMethodPreference(preferring keyTypes: [String], supported: [String]) -> String? {
        var preferred: [String] = []
        for keyType in keyTypes {
            let methods = rsaMethods.contains(keyType)
                ? supported.filter { rsaMethods.contains($0) }
                : supported.filter { $0 == keyType }
            for method in methods where !preferred.contains(method) { preferred.append(method) }
        }
        guard !preferred.isEmpty else { return nil }
        return (preferred + supported.filter { !preferred.contains($0) }).joined(separator: ",")
    }

    private static let rsaMethods: Set<String> = ["ssh-rsa", "rsa-sha2-256", "rsa-sha2-512"]
}

/// The server's host key as sent in the handshake.
public struct SSHHostKey: Sendable, Equatable, CustomStringConvertible {
    /// The raw public key blob (RFC 4253 §6.6 encoding).
    public let blob: Data

    public init(blob: Data) {
        self.blob = blob
    }

    /// The key algorithm, read from the blob (e.g. `ssh-ed25519`).
    public var algorithm: String {
        guard blob.count >= 4 else { return "unknown" }
        let n = blob.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
        guard n > 0, blob.count >= 4 + n,
              let s = String(data: blob.subdata(in: 4..<(4 + n)), encoding: .utf8) else {
            return "unknown"
        }
        return s
    }

    /// OpenSSH-style fingerprint: `SHA256:` + unpadded base64 of SHA-256(blob).
    public var sha256Fingerprint: String {
        let digest = Data(SHA256.hash(data: blob))
        var b64 = digest.base64EncodedString()
        while b64.hasSuffix("=") { b64.removeLast() }
        return "SHA256:" + b64
    }

    public var description: String { "\(algorithm) \(sha256Fingerprint)" }
}

/// A PTY request (`pty-req`, RFC 4254 §6.2).
public struct SSHPTYRequest: Sendable, Equatable {
    public var term: String
    public var columns: Int
    public var rows: Int

    public init(term: String = "xterm-256color", columns: Int = 80, rows: Int = 24) {
        self.term = term
        self.columns = columns
        self.rows = rows
    }
}

/// Errors thrown by `SSHSession` and `SSHChannel`. Task cancellation is
/// reported as Swift's `CancellationError`, not as an `SSHError`.
public enum SSHError: Error, Sendable, Equatable, CustomStringConvertible {
    case resolveFailed(host: String, message: String)
    case connectFailed(errno: Int32, message: String)
    case timedOut
    case handshakeFailed(code: Int32, message: String)
    case hostKeyRejected(SSHHostKey)
    case authenticationFailed(code: Int32, message: String)
    case invalidPrivateKey(code: Int32, message: String)
    /// The key is encrypted and no passphrase was given.
    case passphraseRequired
    /// The passphrase does not decrypt the key (checked on this device).
    case passphraseIncorrect
    /// The server accepts the key only with a signature algorithm we refuse
    /// to use (`ssh-rsa`, RSA with SHA-1); nothing was signed.
    case outdatedSignatureAlgorithm(algorithm: String)
    /// The keyboard-interactive responder failed or gave the wrong number
    /// of answers.
    case responderFailed(message: String)
    /// The `SSHSigner` failed (e.g. Face ID cancelled); nothing was sent.
    case signerFailed(message: String)
    case channelFailed(code: Int32, message: String)
    case disconnected(code: Int32, message: String)
    /// The session (or channel) was closed by this side.
    case closed
    case libssh2(code: Int32, message: String)

    public enum Kind: String, Sendable {
        case network, timeout, handshake, hostKey, authentication, outdatedAlgorithm, privateKey, signer, channel,
             closed, other
    }

    /// True when the failure happened on this device (key, passphrase,
    /// signer, responder), not as a server's rejection (M52).
    public var isLocal: Bool { kind == .privateKey || kind == .signer }

    /// Coarse class for UI and retry decisions.
    public var kind: Kind {
        switch self {
        case .resolveFailed, .connectFailed, .disconnected: return .network
        case .timedOut: return .timeout
        case .handshakeFailed: return .handshake
        case .hostKeyRejected: return .hostKey
        case .authenticationFailed: return .authentication
        case .invalidPrivateKey, .passphraseRequired, .passphraseIncorrect: return .privateKey
        case .outdatedSignatureAlgorithm: return .outdatedAlgorithm
        case .signerFailed, .responderFailed: return .signer
        case .channelFailed: return .channel
        case .closed: return .closed
        case .libssh2: return .other
        }
    }

    public var description: String {
        switch self {
        case let .resolveFailed(host, m): return "cannot resolve \(host): \(m)"
        case let .connectFailed(e, m): return "connect failed (errno \(e)): \(m)"
        case .timedOut: return "timed out"
        case let .handshakeFailed(c, m): return "SSH handshake failed (\(c)): \(m)"
        case let .hostKeyRejected(k): return "host key rejected: \(k)"
        case let .authenticationFailed(c, m): return "authentication failed (\(c)): \(m)"
        case let .invalidPrivateKey(c, m): return "invalid private key (\(c)): \(m)"
        case .passphraseRequired: return "the private key needs a passphrase"
        case .passphraseIncorrect: return "the passphrase does not unlock the private key"
        case let .outdatedSignatureAlgorithm(a): return "server only supports an outdated signature algorithm (\(a))"
        case let .responderFailed(m): return "keyboard-interactive responder failed: \(m)"
        case let .signerFailed(m): return "signer failed: \(m)"
        case let .channelFailed(c, m): return "channel failed (\(c)): \(m)"
        case let .disconnected(c, m): return "disconnected (\(c)): \(m)"
        case .closed: return "closed"
        case let .libssh2(c, m): return "libssh2 error \(c): \(m)"
        }
    }

    /// Maps a libssh2 error code (`LIBSSH2_ERROR_*`) to an `SSHError`.
    /// `phase` decides the class of codes whose meaning depends on context.
    static func from(code: Int32, message: String, phase: Phase) -> SSHError {
        switch code {
        case -18, -19, -15: // AUTHENTICATION_FAILED, PUBLICKEY_UNVERIFIED, PASSWORD_EXPIRED
            return .authenticationFailed(code: code, message: message)
        case -16, -48: // FILE (key parse), KEYFILE_AUTH_FAILED
            return .invalidPrivateKey(code: code, message: message)
        case -13, -43, -7: // SOCKET_DISCONNECT, SOCKET_RECV, SOCKET_SEND
            return .disconnected(code: code, message: message)
        case -9, -30: // TIMEOUT, SOCKET_TIMEOUT
            return .timedOut
        case -2, -3, -5, -8, -10, -11, -17, -51:
            // BANNER_RECV/SEND, KEX_FAILURE, KEY_EXCHANGE_FAILURE, HOSTKEY_INIT/SIGN,
            // METHOD_NONE, ALGO_UNSUPPORTED
            return .handshakeFailed(code: code, message: message)
        case -21, -22, -23, -24, -25, -26, -27: // CHANNEL_*
            return .channelFailed(code: code, message: message)
        default:
            switch phase {
            case .handshake: return .handshakeFailed(code: code, message: message)
            case .channel: return .channelFailed(code: code, message: message)
            default: return .libssh2(code: code, message: message)
            }
        }
    }

    enum Phase { case handshake, auth, channel, other }
}
