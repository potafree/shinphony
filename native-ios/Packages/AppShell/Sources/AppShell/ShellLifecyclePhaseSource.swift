import Foundation
import ShinKit

/// The app's `LifecyclePhaseSource` (architecture §2): `ShellLifecycleObserver` feeds it from `UIApplication`.
public final class ShellLifecyclePhaseSource: LifecyclePhaseSource, @unchecked Sendable {
    private let lock = NSLock()
    private var phase: LifecyclePhase
    private var listeners: [AsyncStream<LifecyclePhase>.Continuation] = []

    public init(_ phase: LifecyclePhase) {
        self.phase = phase
    }

    public func currentPhase() async -> LifecyclePhase {
        lock.withLock { phase }
    }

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
            guard next != phase else { return }
            phase = next
            listeners.forEach { $0.yield(next) }
        }
    }
}
