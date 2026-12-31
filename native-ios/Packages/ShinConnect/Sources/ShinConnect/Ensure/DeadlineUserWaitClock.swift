import Foundation
import ShinKit

/// The `UserWaitClock` of the app, on an injected `AppClock`. A bound stops while the person is being asked something,
/// so reading a host-key dialog or a Face ID prompt does not use up a connect bound. Bounds nest through a task-local:
/// a `userWait` pauses every enclosing bound, not only the nearest. On expiry the body is cancelled and `run` throws
/// `DeadlineExceeded` at once; it does not wait for a body that ignores cancellation. A body that ends after its time
/// ran out, before the timer noticed, also ends in `DeadlineExceeded`, so the result depends on time, not scheduling.
/// When the calling task is cancelled, `run` throws `CancellationError` at once and the body is cancelled.
public final class DeadlineUserWaitClock: UserWaitClock, @unchecked Sendable {
    @TaskLocal private static var innermost: Bound?

    private let clock: any AppClock

    public init(clock: any AppClock) {
        self.clock = clock
    }

    public func run<T: Sendable>(
        within limit: Duration, _ body: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        let bound = Bound(limit: limit, parent: Self.innermost, now: clock.uptime)
        let race = Race<T>()
        let clock = clock
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, any Error>) in
                race.arm(continuation)
                let work = Task {
                    let result: Result<T, any Error>
                    do {
                        result = .success(try await Self.$innermost.withValue(bound) { try await body() })
                    } catch {
                        result = .failure(error)
                    }
                    if bound.finish(now: clock.uptime) {
                        race.settle(result)
                    } else {
                        race.settle(.failure(DeadlineExceeded(limit: limit)))
                    }
                }
                let timer = Task {
                    while await bound.tick(clock) {}
                    if bound.expire() {
                        race.settle(.failure(DeadlineExceeded(limit: limit)))
                        work.cancel()
                    }
                }
                race.attach(work: work, timer: timer)
            }
        } onCancel: {
            race.cancel()
        }
    }

    public func userWait<T: Sendable>(_ prompt: @Sendable () async throws -> T) async rethrows -> T {
        var paused: [Bound] = []
        var next = Self.innermost
        while let bound = next {
            bound.pause(now: clock.uptime)
            paused.append(bound)
            next = bound.parent
        }
        defer {
            let now = clock.uptime
            for bound in paused { bound.resume(now: now) }
        }
        return try await prompt()
    }
}

private final class Bound: @unchecked Sendable {
    let parent: Bound?
    private let lock = NSLock()
    private var remaining: Duration
    private var runningSince: Duration?
    private var waiting = 0
    private var done = false
    private var wake: CheckedContinuation<Void, Never>?

    init(limit: Duration, parent: Bound?, now: Duration) {
        self.parent = parent
        remaining = limit
        runningSince = now
    }

    func pause(now: Duration) {
        lock.withLock {
            waiting += 1
            guard waiting == 1, !done, let since = runningSince else { return }
            remaining = max(.zero, remaining - (now - since))
            runningSince = nil
        }
    }

    func resume(now: Duration) {
        let resumed = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            waiting -= 1
            guard waiting == 0, !done else { return nil }
            runningSince = now
            defer { wake = nil }
            return wake
        }
        resumed?.resume()
    }

    func finish(now: Duration) -> Bool {
        let (inTime, resumed) = lock.withLock { () -> (Bool, CheckedContinuation<Void, Never>?) in
            let used = runningSince.map { now - $0 } ?? .zero
            let inTime = !done && remaining - used > .zero
            done = true
            defer { wake = nil }
            return (inTime, wake)
        }
        resumed?.resume()
        return inTime
    }

    func expire() -> Bool {
        lock.withLock {
            guard !done else { return false }
            done = true
            return true
        }
    }

    func tick(_ clock: any AppClock) async -> Bool {
        enum Next { case stop, sleep(Duration), park }
        let next = lock.withLock { () -> Next in
            if done { return .stop }
            guard let since = runningSince else { return .park }
            let left = remaining - (clock.uptime - since)
            return left <= .zero ? .stop : .sleep(left)
        }
        switch next {
        case .stop:
            return false
        case .sleep(let left):
            do {
                try await clock.sleep(for: left)
            } catch {
                return false
            }
            return true
        case .park:
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let parkNow = lock.withLock { () -> Bool in
                    guard runningSince == nil, !done else { return false }
                    wake = continuation
                    return true
                }
                if !parkNow { continuation.resume() }
            }
            return !Task.isCancelled
        }
    }
}

private final class Race<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, any Error>?
    private var work: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var cancelled = false

    func arm(_ continuation: CheckedContinuation<T, any Error>) {
        lock.withLock { self.continuation = continuation }
    }

    func attach(work: Task<Void, Never>, timer: Task<Void, Never>) {
        let cancelNow = lock.withLock { () -> Bool in
            self.work = work
            self.timer = timer
            return cancelled || continuation == nil
        }
        if cancelNow {
            work.cancel()
            timer.cancel()
        }
    }

    func settle(_ result: Result<T, any Error>) {
        let (waiter, timer) = lock.withLock { () -> (CheckedContinuation<T, any Error>?, Task<Void, Never>?) in
            defer { continuation = nil }
            return (continuation, self.timer)
        }
        timer?.cancel()
        waiter?.resume(with: result)
    }

    func cancel() {
        let (work, timer, waiter) = lock.withLock {
            () -> (Task<Void, Never>?, Task<Void, Never>?, CheckedContinuation<T, any Error>?) in
            cancelled = true
            defer { continuation = nil }
            return (self.work, self.timer, continuation)
        }
        work?.cancel()
        timer?.cancel()
        waiter?.resume(throwing: CancellationError())
    }
}
