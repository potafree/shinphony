import Foundation
import ShinKit

/// A `CredentialGate` that answers from fixed values and keeps every `unlock` request, so a test can assert the number
/// of prompts (zero for a silent intent).
public actor CountingCredentialGate: CredentialGate {
    private let needsUser: Tri
    private let outcome: UnlockOutcome
    public private(set) var unlockRequests: [UnlockRequest] = []

    public init(needsUser: Tri, outcome: UnlockOutcome) {
        self.needsUser = needsUser
        self.outcome = outcome
    }

    public func needsUser(_ request: UnlockRequest) -> Tri { needsUser }

    public func unlock(_ request: UnlockRequest) -> UnlockOutcome {
        unlockRequests.append(request)
        return outcome
    }
}

/// A `TraceSink` that keeps every entry in order.
public final class RecordingTraceSink: TraceSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [TraceEntry] = []

    public init() {}

    public var entries: [TraceEntry] { lock.withLock { recorded } }

    public func record(_ entry: TraceEntry) {
        lock.withLock { recorded.append(entry) }
    }
}

/// A `HostKeyPrompt` that answers from a script and keeps the questions. When the script runs out it repeats the
/// last answer.
public actor ScriptedHostKeyPrompt: HostKeyPrompt {
    private var decisions: [HostKeyDecision]
    public private(set) var questions: [HostKeyQuestion] = []

    public init(decisions: [HostKeyDecision]) {
        self.decisions = decisions
    }

    public func decide(_ question: HostKeyQuestion) -> HostKeyDecision {
        questions.append(question)
        return decisions.count > 1 ? decisions.removeFirst() : decisions.first ?? .reject
    }
}

/// A `LifecyclePhaseSource` a test moves by hand.
public final class ManualLifecyclePhaseSource: LifecyclePhaseSource, @unchecked Sendable {
    private let lock = NSLock()
    private var phase: LifecyclePhase
    private var listeners: [AsyncStream<LifecyclePhase>.Continuation] = []

    public init(_ phase: LifecyclePhase) {
        self.phase = phase
    }

    public func currentPhase() async -> LifecyclePhase { lock.withLock { phase } }

    public func phases() -> AsyncStream<LifecyclePhase> {
        let (stream, continuation) = AsyncStream.makeStream(of: LifecyclePhase.self)
        lock.withLock {
            continuation.yield(phase)
            listeners.append(continuation)
        }
        return stream
    }

    public func set(_ next: LifecyclePhase) {
        lock.withLock {
            phase = next
            listeners.forEach { $0.yield(next) }
        }
    }
}

/// A `RevocationEntry` with fixed answers that keeps the ids it was asked to revoke. An id missing from
/// `hasDeviceKey` answers `unknown`.
public actor CountingRevocationEntry: RevocationEntry {
    private let known: [String: Tri]
    private let outcome: RevocationOutcome
    public private(set) var revokedServerIDs: [String] = []

    public init(hasDeviceKey: [String: Tri], outcome: RevocationOutcome) {
        known = hasDeviceKey
        self.outcome = outcome
    }

    public func hasDeviceKey(serverID: String) -> Tri { known[serverID] ?? .unknown }

    public func revoke(serverID: String) -> RevocationOutcome {
        revokedServerIDs.append(serverID)
        return outcome
    }
}
