import Foundation

/// The app's source of time. Logic packages take one by injection and never read `Date()` or sleep on a system clock,
/// so tests run on `ShinKitTesting.ManualClock` without waiting.
public protocol AppClock: Sendable {
    /// Monotonic time since an arbitrary origin. Use it for bounds and durations.
    var uptime: Duration { get }
    /// Wall-clock time. Use it only for timestamps that are stored or shown.
    var wallTime: Date { get }
    /// Suspends for `duration` of `uptime`. Throws `CancellationError` when the task is cancelled.
    func sleep(for duration: Duration) async throws
}

/// Thrown by `UserWaitClock.run(within:_:)` when the bound ran out.
public struct DeadlineExceeded: Error, Sendable, Hashable {
    public let limit: Duration

    public init(limit: Duration) {
        self.limit = limit
    }
}

/// Bounds that do not count the time a person takes to decide. Time spent reading a host-key dialog or a Face ID
/// prompt is not the server's or the network's, so it must not use up a connect bound.
public protocol UserWaitClock: Sendable {
    /// Runs `body` and throws `DeadlineExceeded` once `limit` has passed, not counting time spent inside `userWait`.
    /// Bounds nest: a `userWait` pauses every enclosing bound.
    func run<T: Sendable>(within limit: Duration, _ body: @escaping @Sendable () async throws -> T) async throws -> T

    /// Runs `prompt` (something that waits for the user) with every enclosing bound paused.
    func userWait<T: Sendable>(_ prompt: @Sendable () async throws -> T) async rethrows -> T
}
