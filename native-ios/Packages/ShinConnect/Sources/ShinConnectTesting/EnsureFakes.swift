import ShinConnect
import ShinKit

/// One `ensureConnected` call as a `ScriptedConnectionEnsurer` received it.
public struct EnsureCall: Sendable, Equatable {
    public let target: EnsureTarget
    public let intent: ConnectIntent
    public let entry: EnsureEntry
}

/// A `ConnectionEnsurer` that answers from a script and keeps every call. An exhausted script answers `.cancelled`.
public actor ScriptedConnectionEnsurer: ConnectionEnsurer {
    private var outcomes: [EnsureOutcome]
    public private(set) var calls: [EnsureCall] = []
    public private(set) var disconnected: [String] = []
    public private(set) var ended: [String] = []

    public init(outcomes: [EnsureOutcome]) {
        self.outcomes = outcomes
    }

    public func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) -> EnsureOutcome {
        calls.append(EnsureCall(target: target, intent: intent, entry: entry))
        return outcomes.isEmpty ? .cancelled : outcomes.removeFirst()
    }

    public func disconnect(_ targetID: String) {
        disconnected.append(targetID)
    }

    public func connectionEnded(_ targetID: String) {
        ended.append(targetID)
    }
}
