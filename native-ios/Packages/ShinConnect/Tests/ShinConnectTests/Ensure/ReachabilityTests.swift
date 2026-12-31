import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

/// PW-D2 (#979, #732 + D7): Home's header reads the pool's per-computer reachability. A lease released on purpose
/// resumes (not down), and the resume is bounded: 90 s or a network path change make it neutral again.
final class ReachabilityTests: XCTestCase {
    func testReleasedLeaseShowsResumingThenExpiresAfter90sOrPathChange() async throws {
        let world = EnsureWorld()
        let lease = try await XCTUnwrapAsync(await world.pool.lease(ServiceLeaseTests.service, intent: .silent, entry: .poll).lease)
        var reach = await world.pool.reachability()
        XCTAssertEqual(reach["s1"], .live)
        world.lifecycle.set(.background)
        await lease.release()
        let since = world.clock.wallTime
        await eventually { await world.pool.reachability()["s1"] == .resuming(since: since) }
        reach = await world.pool.reachability()
        XCTAssertEqual(reach["s1"], .resuming(since: since), "an intentional release is not down (#732)")
        world.clock.advance(by: .seconds(89))
        reach = await world.pool.reachability()
        XCTAssertEqual(reach["s1"], .resuming(since: since))
        world.clock.advance(by: .seconds(2))
        reach = await world.pool.reachability()
        XCTAssertNil(reach["s1"], "past 90 s the header goes neutral and rechecks (D7)")

        // Path change: resuming ends at once.
        world.lifecycle.set(.active)
        let again = try await XCTUnwrapAsync(await world.pool.lease(ServiceLeaseTests.service, intent: .silent, entry: .poll).lease)
        reach = await world.pool.reachability()
        XCTAssertEqual(reach["s1"], .live)
        world.lifecycle.set(.background)
        await again.release()
        await eventually { if case .resuming = await world.pool.reachability()["s1"] { true } else { false } }
        await world.pool.pathChanged()
        reach = await world.pool.reachability()
        XCTAssertNil(reach["s1"])

        // A failed dial is down, with its cause.
        let failing = EnsureWorld(connector: ScriptConnector([], then: .fail(.refused)))
        let outcome = await failing.pool.lease(ServiceLeaseTests.service, intent: .silent, entry: .poll)
        XCTAssertNil(outcome.lease)
        let down = await failing.pool.reachability()
        XCTAssertEqual(down["s1"].map { if case .down = $0 { "down" } else { "other" } }, "down")
    }

    func testReachabilityUpdatesPublishResumingAndExpiry() async throws {
        let world = EnsureWorld()
        let stream = await world.pool.reachabilityUpdates()
        let seen = Recorded<[String: ServerReachability]>()
        let watcher = Task { for await value in stream { seen.add(value) } }
        let lease = try await XCTUnwrapAsync(await world.pool.lease(ServiceLeaseTests.service, intent: .silent, entry: .poll).lease)
        await lease.release()
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(33))
        await eventually { seen.values.last?["s1"].map { if case .resuming = $0 { true } else { false } } ?? false }
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(99))
        await eventually { seen.values.last?["s1"] == nil && seen.values.count >= 3 }
        watcher.cancel()
    }
}

final class Recorded<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [T] = []
    var values: [T] { lock.withLock { items } }
    func add(_ value: T) { lock.withLock { items.append(value) } }
}
