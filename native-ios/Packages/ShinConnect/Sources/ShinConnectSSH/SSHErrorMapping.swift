import ShinConnect
import ShinKit
import ShinSSH

/// Where in a hop's life an `SSHError` happened; it decides what a timeout means and which stage fails.
public enum SSHPhase: Sendable, Hashable, CaseIterable {
    case handshake
    case authentication
    case channel
}

extension ConnectFailure {
    /// Classifies a ShinSSH error once, where it is raised. Local errors (key, passphrase, signer) stay local (M52).
    public init(sshError: SSHError, hop: HopScope, phase: SSHPhase) {
        let cause: ConnectCause
        switch sshError {
        case .resolveFailed: cause = .dns
        case .connectFailed(let errno, let message): cause = .socket(errno: errno, message: message)
        case .timedOut: cause = phase == .authentication ? .authTimeout : .timeout
        case .handshakeFailed: cause = .kexFailed
        case .hostKeyRejected: cause = .hostKeyUntrusted
        case .authenticationFailed: cause = .authRejected
        case .invalidPrivateKey, .passphraseRequired, .passphraseIncorrect: cause = .privateKey
        case .outdatedSignatureAlgorithm: cause = .outdatedAlgorithm
        case .signerFailed, .responderFailed: cause = .signerFailed
        case .channelFailed: cause = .channelRefused
        case .disconnected(let code, _): cause = code == -13 ? .closed : .reset
        case .closed: cause = .closed
        case .libssh2: cause = .other
        }
        self.init(hop: hop, stage: phase == .channel ? .channel : .session, cause: cause)
    }
}
