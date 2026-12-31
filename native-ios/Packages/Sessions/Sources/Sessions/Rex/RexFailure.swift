import Foundation
import ShinL10n

public enum RexFailureCategory: String, Equatable, Sendable {
    case unsupported
    case permissionDenied
    case timeout
    case unavailable
}

/// Port of Dart `RexFailure` + `rexFailure()`. Carries no raw server
/// message, output, ticket or reconnect token.
public struct RexFailure: Error, Equatable, Sendable, CustomStringConvertible {
    public let code: String
    /// Rex's own error code behind `code` (`conflict`, ...); never its message.
    public let cause: String?

    public init(_ code: String, cause: String? = nil) {
        self.code = code
        self.cause = cause
    }

    public var description: String { "Rex: \(code)" }

    public var retryable: Bool {
        ![
            "snapshot_unsupported", "unsupported_snapshot", "invalid_snapshot", "snapshot_limit",
            "update_required", "invalid_target", "server_stopped", "not_installed", "permission_denied",
            "local_socket_required", "local_pipe_required",
        ].contains(code)
    }

    public var category: RexFailureCategory {
        switch code {
        case "update_required", "local_socket_required", "local_pipe_required": return .unsupported
        case "permission_denied": return .permissionDenied
        case "timeout": return .timeout
        default: return .unavailable
        }
    }

    public var providerFailureKind: RemoteProviderFailureKind {
        switch category {
        case .unsupported: return .unsupported
        case .permissionDenied: return .permissionDenied
        case .timeout: return .timeout
        case .unavailable: return .unavailable
        }
    }

    public var providerFailure: RemoteProviderFailure {
        RemoteProviderFailure(providerFailureKind, message)
    }

    public var providerException: RemoteProviderException {
        RemoteProviderException(failure: providerFailure)
    }

    /// Rex's own reason, in words, instead of "could not be detected".
    public var message: String {
        switch code {
        case "not_installed": return L10n.Logic.rexNotInstalled
        case "permission_denied": return L10n.Logic.rexPermissionDenied
        case "server_stopped": return L10n.Logic.rexServerStopped
        case "timeout": return L10n.Logic.rexTimeout
        case "server_gone", "disconnected": return L10n.Logic.rexServerGone
        case "update_required": return L10n.Logic.rexUpdateRequired(RexControl.minimumVersion)
        case "invalid_status": return L10n.Logic.rexInvalidStatus
        case "session_limit": return L10n.Logic.rexSessionLimit
        case "block_limit": return L10n.Logic.rexBlockLimit
        case "view_unavailable": return L10n.Logic.rexViewUnavailable(cause.map { " (Rex: \($0))" } ?? "")
        case "target_gone", "session_not_found": return L10n.Logic.rexTargetGone
        case "target_changed": return L10n.Logic.rexTargetChanged
        case "local_socket_required": return L10n.Logic.rexLocalSocket
        case "local_pipe_required": return L10n.Logic.rexLocalPipe
        default: return L10n.Logic.rexReportedCode(code)
        }
    }
}
