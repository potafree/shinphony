import Foundation
import ShinConnect
import ShinKit
import ShinKitTesting
import XCTest

final class UserWaitTests: XCTestCase {
    private struct Boom: Error, Equatable {}

    func testABodySlowerThanTheLimitTimesOut() async throws {
        let world = World()
        let result = world.bounded { [world] in
            try await world.work(0)
            return "done"
        }
        await world.pass(.milliseconds(600), at: 0)
        let value = try await result.value
        XCTAssertEqual(value, "timeout")
    }

    func testTimeInsideAUserPromptDoesNotCount() async throws {
        let world = World()
        let result = world.bounded { [world] in
            try await world.work(0)
            try await world.waits.userWait { try await world.work(1) }
            try await world.work(2)
            return "done"
        }
        await world.pass(.milliseconds(100), at: 0)
        await world.pass(.milliseconds(600), at: 1)
        await world.pass(.milliseconds(100), at: 2)
        let value = try await result.value
        XCTAssertEqual(value, "done")
    }

    func testTimeOutsideThePromptStillCountsAfterIt() async throws {
        let world = World()
        let result = world.bounded { [world] in
            try await world.waits.userWait { try await world.work(0) }
            try await world.work(1)
            return "done"
        }
        await world.pass(.milliseconds(400), at: 0)
        await world.pass(.milliseconds(600), at: 1)
        let value = try await result.value
        XCTAssertEqual(value, "timeout")
    }

    func testAPromptPausesEveryEnclosingDeadline() async throws {
        let world = World()
        let result = world.bounded { [world] in
            try await world.waits.run(within: World.limit) {
                try await world.waits.userWait { try await world.work(0) }
                return "done"
            }
        }
        await world.pass(.milliseconds(600), at: 0)
        let value = try await result.value
        XCTAssertEqual(value, "done")
    }

    func testErrorsPassThroughAndALateTimerDoesNotFire() async throws {
        let world = World()
        do {
            _ = try await world.bounded { throw Boom() }.value
            XCTFail("the error must pass through")
        } catch let error as Boom {
            XCTAssertEqual(error, Boom())
        }
        while world.clock.sleeperCount > 0 { await Task.yield() }
        world.clock.advance(by: .milliseconds(400))
        XCTAssertEqual(world.clock.sleeperCount, 0)
    }
}

private final class World: @unchecked Sendable {
    static let limit: Duration = .milliseconds(300)

    let clock = ManualClock()
    let waits: DeadlineUserWaitClock
    private let lock = NSLock()
    private var waiting: [Int: CheckedContinuation<Void, any Error>] = [:]
    private var cancelled: Set<Int> = []

    init() {
        waits = DeadlineUserWaitClock(clock: clock)
    }

    func bounded(_ body: @escaping @Sendable () async throws -> String) -> Task<String, any Error> {
        let waits = waits
        return Task {
            do {
                return try await waits.run(within: Self.limit, body)
            } catch is DeadlineExceeded {
                return "timeout"
            }
        }
    }

    func work(_ step: Int) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                let stop = lock.withLock { () -> Bool in
                    if cancelled.contains(step) { return true }
                    waiting[step] = continuation
                    return false
                }
                if stop { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let continuation = lock.withLock { () -> CheckedContinuation<Void, any Error>? in
                cancelled.insert(step)
                return waiting.removeValue(forKey: step)
            }
            continuation?.resume(throwing: CancellationError())
        }
    }

    func pass(_ time: Duration, at step: Int) async {
        while lock.withLock({ waiting[step] == nil }) { await Task.yield() }
        clock.advance(by: time)
        lock.withLock { waiting.removeValue(forKey: step) }?.resume()
    }
}
