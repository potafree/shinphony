import Foundation
import ShinKit

/// An `AppClock` whose time moves only when a test calls `advance(by:)`. Sleepers wake in deadline order.
public final class ManualClock: AppClock, @unchecked Sendable {
    private struct Sleeper {
        let id: Int
        let deadline: Duration
        let continuation: CheckedContinuation<Void, any Error>
    }

    private let lock = NSLock()
    private var now: Duration = .zero
    private var wall: Date
    private var sleepers: [Sleeper] = []
    private var nextID = 0
    private var cancelledBeforeSleeping: Set<Int> = []

    public init(wallTime: Date = Date(timeIntervalSince1970: 0)) {
        wall = wallTime
    }

    public var uptime: Duration { lock.withLock { now } }
    public var wallTime: Date { lock.withLock { wall } }
    public var sleeperCount: Int { lock.withLock { sleepers.count } }

    public func sleep(for duration: Duration) async throws {
        let id = lock.withLock { () -> Int in
            nextID += 1
            return nextID
        }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let resumeNow: Result<Void, any Error>? = lock.withLock {
                    if cancelledBeforeSleeping.remove(id) != nil { return .failure(CancellationError()) }
                    if duration <= .zero { return .success(()) }
                    sleepers.append(Sleeper(id: id, deadline: now + duration, continuation: continuation))
                    return nil
                }
                if let resumeNow { continuation.resume(with: resumeNow) }
            }
        } onCancel: {
            let sleeper = lock.withLock { () -> Sleeper? in
                guard let index = sleepers.firstIndex(where: { $0.id == id }) else {
                    cancelledBeforeSleeping.insert(id)
                    return nil
                }
                return sleepers.remove(at: index)
            }
            sleeper?.continuation.resume(throwing: CancellationError())
        }
    }

    /// Moves time forward and wakes every sleeper whose deadline has passed.
    public func advance(by duration: Duration) {
        let due = lock.withLock { () -> [Sleeper] in
            now += duration
            let parts = duration.components
            wall = wall.addingTimeInterval(Double(parts.seconds) + Double(parts.attoseconds) / 1e18)
            let due = sleepers.filter { $0.deadline <= now }.sorted { $0.deadline < $1.deadline }
            sleepers.removeAll { $0.deadline <= now }
            return due
        }
        due.forEach { $0.continuation.resume() }
    }

    /// Returns once at least `count` tasks are suspended in `sleep`, so a test can advance time without racing them.
    public func waitForSleepers(_ count: Int) async {
        while sleeperCount < count { await Task.yield() }
    }
}
