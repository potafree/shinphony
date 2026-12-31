import ShinKit

/// What part of a connection failed.
public enum ConnectStage: String, Sendable, Hashable, CaseIterable {
    /// Reaching the hop and signing in.
    case session
    /// Opening a shell, exec or forwarding channel after sign-in.
    case channel
    /// The SFTP subsystem after sign-in.
    case sftp
}

/// Why a connection failed. A closed list; `code` is the stable name used in traces and diagnostics.
public enum ConnectCause: String, Sendable, Hashable, CaseIterable {
    case dns
    case refused
    case unreachable
    case reset
    case closed
    case kexFailed = "kex_failed"
    case timeout
    case authTimeout = "auth_timeout"
    case hostKeyChanged = "host_key_changed"
    case hostKeyUntrusted = "host_key_untrusted"
    case hostKeySignature = "host_key_signature"
    case authRejected = "auth_rejected"
    case outdatedAlgorithm = "outdated_algorithm"
    case unlockCancelled = "face_id_cancelled"
    case unlockUnavailable = "face_id_unavailable"
    case unlockInterrupted = "unlock_interrupted"
    case passwordUnavailable = "password_unavailable"
    case keyUnavailable = "key_unavailable"
    case privateKey = "private_key"
    case signerFailed = "signer_failed"
    case sshMissing = "ssh_missing"
    case channelRefused = "channel_refused"
    case sftpPermission = "sftp_permission"
    case sftpMissing = "sftp_missing"
    case sftpNoSpace = "sftp_no_space"
    case sftpFailed = "sftp_failed"
    case local
    case other

    public var code: String { rawValue }

    /// The failure happened on this device (unlock, stored secret, key, signer). Never a server's refusal (M52).
    public var isLocal: Bool {
        switch self {
        case .unlockCancelled, .unlockUnavailable, .unlockInterrupted, .passwordUnavailable, .keyUnavailable,
             .privateKey, .signerFailed, .local:
            true
        default:
            false
        }
    }

    /// A local unlock that did not complete.
    public var isUnlock: Bool {
        self == .unlockCancelled || self == .unlockUnavailable || self == .unlockInterrupted
    }

    /// Worth one automatic retry when it happens before sign-in.
    public var isTransient: Bool {
        self == .reset || self == .closed || self == .kexFailed || self == .timeout
    }
}

/// A classified connection failure: which hop, which stage, which cause. Built once where the fact is known.
public struct ConnectFailure: Error, Sendable, Hashable {
    public let hop: HopScope
    public let stage: ConnectStage
    public let cause: ConnectCause
    /// The connect path already retried once before giving up.
    public let retried: Bool
    /// What failed on this device and why, when a stored credential could not be used (#735).
    public let detail: CredentialFailureDetail?

    public init(hop: HopScope, stage: ConnectStage, cause: ConnectCause, retried: Bool = false,
                detail: CredentialFailureDetail? = nil) {
        self.hop = hop
        self.stage = stage
        self.cause = cause
        self.retried = retried
        self.detail = detail
    }

    public var isJump: Bool {
        if case .jump = hop { return true }
        return false
    }

    /// `cause.code`, prefixed with `jump_` when a jump host's session failed for a reason that is not a local unlock.
    public var code: String {
        isJump && stage == .session && !cause.isUnlock ? "jump_\(cause.code)" : cause.code
    }

    public var isLocal: Bool { cause.isLocal }

    /// A transient cause before sign-in (session stage), so one automatic retry may help.
    public var isTransient: Bool { stage == .session && cause.isTransient }

    /// The same failure, marked as already retried.
    public func markedRetried() -> ConnectFailure {
        ConnectFailure(hop: hop, stage: stage, cause: cause, retried: true, detail: detail)
    }
}
