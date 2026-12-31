import ShinKit

extension ConnectCause {
    /// A socket error from connect, by errno; the message decides only for name lookups and unknown errnos.
    public static func socket(errno: Int32?, message: String) -> ConnectCause {
        let text = message.lowercased()
        if text.contains("host lookup") || text.contains("nodename nor servname")
            || text.contains("name or service not known") {
            return .dns
        }
        switch errno {
        case 61, 111, 10061: return .refused
        case 54, 104, 10054, 32, 57, 107: return .reset
        case 60, 110, 10060: return .timeout
        case 50, 51, 64, 65, 100, 101, 112, 113, 10051, 10065: return .unreachable
        default: break
        }
        if text.contains("reset") { return .reset }
        if text.contains("refused") { return .refused }
        if text.contains("timed out") { return .timeout }
        return .unreachable
    }

    /// A local unlock that did not complete; nil for `.unlocked`.
    public init?(unlock outcome: UnlockOutcome) {
        switch outcome {
        case .unlocked: return nil
        case .cancelled: self = .unlockCancelled
        case .unavailable: self = .unlockUnavailable
        case .interrupted: self = .unlockInterrupted
        }
    }

    /// An SFTP status (RFC draft-ietf-secsh-filexfer-02 §7).
    public init(sftpStatus: UInt32, message: String) {
        switch sftpStatus {
        case 3: self = .sftpPermission
        case 2: self = .sftpMissing
        default: self = message.lowercased().contains("no space") ? .sftpNoSpace : .sftpFailed
        }
    }
}

/// The flow a connection was made for, as recorded in the trace.
public enum ConnectFlow: String, Sendable, Hashable, CaseIterable {
    case terminal
    case picker
    case hookPage = "hook_page"
    case notificationSetup = "notification_setup"
    case upload
    case other

    public var code: String { rawValue }
}

/// The trace reasons of the connect chain (TR1).
public enum ConnectTraceReason: String, TraceReason, CaseIterable {
    case sshFailed = "ssh_failed"

    public var step: TraceStep { TraceStep(rawValue: "connect") }
    public var code: String { rawValue }
}

extension ConnectFailure {
    /// `jump` or `target` for a session failure, otherwise the stage.
    public var traceStage: String {
        switch stage {
        case .session: isJump ? "jump" : "target"
        case .channel, .sftp: stage.rawValue
        }
    }

    /// One trace entry for this failure: no host, user or remote text, only flow, stage, cause code and attempt, plus
    /// the fixed codes of `detail` (`key_src`, `key_fail`, `status`, `prompt`).
    public func record(into sink: any TraceSink, flow: ConnectFlow, attempt: Int, retrying: Bool) {
        var data: [String: TraceValue] = [
            "flow": .string(flow.code), "stage": .string(traceStage), "cause": .string(code), "attempt": .int(attempt),
        ]
        if let detail {
            data["key_src"] = .string(detail.source)
            data["key_fail"] = .string(detail.reason)
            if let status = detail.status { data["status"] = .int(status) }
            if let prompted = detail.prompted { data["prompt"] = .bool(prompted) }
        }
        sink.record(.stopped(retrying ? .retry : .fail, reason: ConnectTraceReason.sshFailed, data: data))
    }
}
