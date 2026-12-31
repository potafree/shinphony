import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

final class EnsureDeadlineTests: XCTestCase {
    func testTheDeadlineCancelsADialWhoseSignInIsIncomplete() async {
        let world = EnsureWorld(connector: ScriptConnector([.hold]), policy: EnsurePolicy(connectBound: .seconds(5)))
        let task = world.ensure(EnsureWorld.target(), .interactive, .foreground)
        while await world.connector.holding == 0 { await Task.yield() }
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(5))
        let outcome = await task.value
        guard case .connect(let failure)? = outcome.failure?.cause else { return XCTFail(outcome.label) }
        XCTAssertEqual(failure.cause, .timeout)
        await world.connector.releaseHolds()
        while await world.connector.holding > 0 { await Task.yield() }
        let cancelled = await world.connector.cancelledHolds
        XCTAssertEqual(cancelled, 1)
    }

    func testTheDeadlineIncludesSignInAndClosesALateConnectionWithoutProbing() async throws {
        let world = EnsureWorld(connector: ScriptConnector([.hold]), policy: EnsurePolicy(connectBound: .seconds(5)))
        let task = world.ensure(EnsureWorld.target(attach: EnsureWorld.work), .interactive, .foreground)
        while await world.connector.holding == 0 { await Task.yield() }
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(5))
        let outcome = await task.value
        XCTAssertEqual(outcome.label, "failed")
        await world.connector.releaseHolds()
        let late = try await waitForConnection(world)
        while await !late.closed { await Task.yield() }
        let commands = await late.commands
        XCTAssertEqual(commands, [])
        let checks = await world.check.checks
        XCTAssertEqual(checks, [])
    }

    func testActiveConnectsKeepABoundedSlotUntilTheirDialReturns() async {
        let world = EnsureWorld(connector: ScriptConnector([.hold, .hold, .hold, .hold]),
                                policy: EnsurePolicy(maxDialsInFlight: 4))
        let tasks = (1...4).map { world.ensure(EnsureWorld.target("session-\($0)"), .interactive, .switchTo) }
        while await world.connector.holding < 4 { await Task.yield() }
        let next = world.ensure(EnsureWorld.target("session-5"), .interactive, .switchTo)
        for _ in 0..<200 { await Task.yield() }
        let blocked = await world.connector.dials
        XCTAssertEqual(blocked, 4)
        await world.connector.releaseHolds()
        for task in tasks + [next] {
            let outcome = await task.value
            XCTAssertEqual(outcome.label, "connected")
        }
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 5)
    }

    func testCancelDuringSignInClosesTheLateConnectionBeforeTheTargetCheck() async throws {
        let world = EnsureWorld(connector: ScriptConnector([.hold]))
        let task = world.ensure(EnsureWorld.target(attach: EnsureWorld.terminal), .interactive, .tap)
        while await world.connector.holding == 0 { await Task.yield() }
        task.cancel()
        let outcome = await task.value
        XCTAssertEqual(outcome.label, "cancelled")
        await world.connector.releaseHolds()
        let late = try await waitForConnection(world)
        while await !late.closed { await Task.yield() }
        let checks = await world.check.checks
        XCTAssertEqual(checks, [])
    }

    /// #896: DeadlineExceeded on a hung connector must release its DialSlot immediately so subsequent dials
    /// (maxDialsInFlight + 2) succeed without deadlock, and orphaned exits must never double-release.
    func testDeadlineExceededOnHungConnectorReleasesDialSlotForSubsequentDials() async {
        let limit = 4
        let world = EnsureWorld(
            connector: ScriptConnector(Array(repeating: .hold, count: limit), then: .connect),
            policy: EnsurePolicy(connectBound: .seconds(5), maxDialsInFlight: limit)
        )
        let hung = (1...limit).map { world.ensure(EnsureWorld.target("hung-\($0)"), .interactive, .foreground) }
        while await world.connector.holding < limit { await Task.yield() }
        await world.clock.waitForSleepers(limit)
        world.clock.advance(by: .seconds(5))
        for task in hung {
            let outcome = await task.value
            guard case .connect(let failure)? = outcome.failure?.cause else {
                return XCTFail("expected timeout, got \(outcome.label)")
            }
            XCTAssertEqual(failure.cause, .timeout)
        }

        // All `limit` hung connectors are still parked, yet `limit + 2` new dials must succeed immediately.
        let followUps = (1...(limit + 2)).map {
            world.ensure(EnsureWorld.target("after-timeout-\($0)"), .interactive, .switchTo)
        }
        let completed = await waitForAll(followUps, maxYields: 2_000)
        guard completed else {
            followUps.forEach { $0.cancel() }
            await world.connector.releaseHolds()
            XCTFail("DialSlots leaked on DeadlineExceeded: subsequent dials deadlocked while hung connectors remained parked")
            return
        }
        for task in followUps {
            let outcome = await task.value
            XCTAssertEqual(outcome.label, "connected")
        }

        // Release the orphaned hung connectors and verify no double-release broke the concurrency limit.
        await world.connector.releaseHolds()
        while await world.connector.holding > 0 { await Task.yield() }
        let dialsBefore = await world.connector.dials
        await world.connector.push(Array(repeating: .hold, count: limit) + [.connect])
        let live = (1...limit).map { world.ensure(EnsureWorld.target("live-\($0)"), .interactive, .switchTo) }
        while await world.connector.holding < limit { await Task.yield() }
        let overflow = world.ensure(EnsureWorld.target("live-overflow"), .interactive, .switchTo)
        for _ in 0..<200 { await Task.yield() }
        let dialsWhileFull = await world.connector.dials
        XCTAssertEqual(dialsWhileFull - dialsBefore, limit, "maxDialsInFlight must remain accurately enforced after orphaned exits")
        await world.connector.releaseHolds()
        for task in live + [overflow] {
            let outcome = await task.value
            XCTAssertEqual(outcome.label, "connected")
        }
    }

    /// #896: Cancellation on a hung connector must also release its DialSlot immediately without double-release.
    func testCancelledHungConnectorReleasesDialSlotWithoutDoubleRelease() async {
        let limit = 4
        let world = EnsureWorld(
            connector: ScriptConnector(Array(repeating: .hold, count: limit), then: .connect),
            policy: EnsurePolicy(maxDialsInFlight: limit)
        )
        let cancelled = (1...limit).map { world.ensure(EnsureWorld.target("cancel-\($0)"), .interactive, .switchTo) }
        while await world.connector.holding < limit { await Task.yield() }
        for task in cancelled {
            task.cancel()
            let outcome = await task.value
            XCTAssertEqual(outcome.label, "cancelled")
        }

        let followUps = (1...(limit + 2)).map {
            world.ensure(EnsureWorld.target("after-cancel-\($0)"), .interactive, .switchTo)
        }
        let completed = await waitForAll(followUps, maxYields: 2_000)
        guard completed else {
            followUps.forEach { $0.cancel() }
            await world.connector.releaseHolds()
            XCTFail("DialSlots leaked on cancellation: subsequent dials deadlocked while hung connectors remained parked")
            return
        }
        for task in followUps {
            let outcome = await task.value
            XCTAssertEqual(outcome.label, "connected")
        }
        await world.connector.releaseHolds()
        while await world.connector.holding > 0 { await Task.yield() }
    }

    private func waitForAll(_ tasks: [Task<EnsureOutcome, Never>], maxYields: Int) async -> Bool {
        let done = Done()
        let waiter = Task {
            for task in tasks { _ = await task.value }
            done.set()
        }
        for _ in 0..<maxYields {
            if done.isSet { return true }
            await Task.yield()
        }
        waiter.cancel()
        return done.isSet
    }

    private func waitForConnection(_ world: EnsureWorld) async throws -> FakeChainConnection {
        while await world.connector.connections.isEmpty { await Task.yield() }
        return try await XCTUnwrapAsync(await world.connector.connections.first)
    }
}
