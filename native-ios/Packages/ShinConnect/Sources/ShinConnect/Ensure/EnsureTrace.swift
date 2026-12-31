import ShinKit

/// Every early return of `ConnectionPool.ensureConnected`, one case per return path (TR1). Each is recorded once,
/// with the entry as `trigger`.
public enum EnsureStop: String, TraceReason, CaseIterable {
    case background
    case userDisconnected = "user_disconnected"
    case needsUser = "needs_user"
    case cancelled
    case targetGone = "target_gone"
    case targetUnconfirmed = "target_unconfirmed"
    case failed

    public var step: TraceStep { TraceStep(rawValue: "connect") }

    /// The code in ShinTrace's list; `held` in the entry's data tells apart stops that share one.
    public var code: String {
        switch self {
        case .background: "not_front"
        case .userDisconnected, .cancelled: "ensure"
        case .needsUser: "needs_prompt"
        case .targetGone: "open_gone"
        case .targetUnconfirmed: "host_unreachable"
        case .failed: "failed"
        }
    }

    var stop: TraceStop {
        switch self {
        case .background, .userDisconnected, .needsUser, .cancelled: .skip
        case .targetGone, .targetUnconfirmed, .failed: .fail
        }
    }
}

/// Steps of `ConnectionPool` that went on: a connect, a live connection kept or replaced, a target check retried,
/// a tap held until the app is in front.
public enum EnsureStep: String, TraceReason, CaseIterable {
    case ensured
    case alive
    case probeFailed = "probe_failed"
    case hostWait = "host_wait"
    case deferred

    public var step: TraceStep { TraceStep(rawValue: "connect") }

    public var code: String {
        switch self {
        case .ensured: "ensure"
        case .alive: "alive"
        case .probeFailed: "probe_failed"
        case .hostWait: "host_wait"
        case .deferred: "not_front"
        }
    }
}
