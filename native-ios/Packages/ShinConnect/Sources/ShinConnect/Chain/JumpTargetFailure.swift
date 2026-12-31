import Foundation
import ShinKit

/// Why the jump host's `ssh` could not reach or sign in to the target.
public enum JumpTargetFailureKind: String, Sendable, Hashable, CaseIterable {
    /// `ssh` is not installed (or not on PATH) on the jump host.
    case sshMissing
    /// BatchMode refused: the jump host has no key the target accepts.
    case authenticationRefused
    /// The jump host's known_hosts does not know, or no longer matches, the target.
    case hostKey
    case unresolved
    case connectionRefused
    /// Timed out, or no route from the jump host.
    case unreachable
    case unknown

    /// The cause as the rest of the connect path classifies it.
    public var cause: ConnectCause {
        switch self {
        case .sshMissing: .sshMissing
        case .authenticationRefused: .authRejected
        case .hostKey: .hostKeyUntrusted
        case .unresolved: .dns
        case .connectionRefused: .refused
        case .unreachable: .unreachable
        case .unknown: .other
        }
    }
}

/// A classified failure of `ssh` run on the jump host, read from its stderr and exit status.
public struct JumpTargetFailure: Error, Sendable, Hashable {
    public let kind: JumpTargetFailureKind
    /// ssh's first useful stderr line, cleaned and at most 200 characters; nil when ssh printed nothing useful.
    public let detail: RemoteText?

    public init(kind: JumpTargetFailureKind, detail: RemoteText?) {
        self.kind = kind
        self.detail = detail
    }

    /// Reads ssh's stderr. Matching on ssh's text is the only signal an exec channel gives.
    public static func classify(stderr: String, exitCode: Int32?) -> JumpTargetFailure {
        let text = stderr.lowercased()
        let kind: JumpTargetFailureKind
        if text.contains("host key verification failed") || text.contains("remote host identification has changed")
            || text.contains("no matching host key type") {
            kind = .hostKey
        } else if text.contains("permission denied") {
            kind = .authenticationRefused
        } else if text.contains("could not resolve hostname") || text.contains("name or service not known") {
            kind = .unresolved
        } else if text.contains("connection refused") {
            kind = .connectionRefused
        } else if text.contains("connection timed out") || text.contains("operation timed out")
            || text.contains("no route to host") || text.contains("network is unreachable") {
            kind = .unreachable
        } else if text.contains("command not found") || text.contains("ssh: not found") || exitCode == 127 {
            kind = .sshMissing
        } else {
            kind = .unknown
        }
        return JumpTargetFailure(kind: kind, detail: firstUsefulLine(stderr))
    }

    /// As a connect failure of the last jump host's session (`jump_…` codes).
    public func connectFailure(jumpIndex: Int) -> ConnectFailure {
        ConnectFailure(hop: .jump(index: jumpIndex), stage: .session, cause: kind.cause)
    }

    private static func firstUsefulLine(_ stderr: String) -> RemoteText? {
        var sawUnreadable = false
        for raw in stderr.split(omittingEmptySubsequences: true, whereSeparator: { $0 == "\n" || $0 == "\r\n" || $0 == "\r" }) {
            switch RemoteText(String(raw), max: 200) {
            case .unreadable:
                sawUnreadable = true
            case .readable(let line):
                if line.isEmpty || line.lowercased().hasPrefix("debug1:") { continue }
                return .readable(line)
            }
        }
        return sawUnreadable ? .unreadable : nil
    }
}
