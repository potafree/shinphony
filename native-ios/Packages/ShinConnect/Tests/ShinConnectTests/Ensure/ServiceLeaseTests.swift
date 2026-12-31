import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

/// PW-D2 (#979, D6): control-plane reads share one `.service` transport per computer and count leases on it; bulk
/// SFTP gets its own `.transfer` transport so a 16 MiB write never queues a Home read behind it.
final class ServiceLeaseTests: XCTestCase {
    static let service = EnsureTarget(role: .service(serverID: "s1"), plan: EnsureWorld.plan, attach: nil)
    static let transfer = EnsureTarget(role: .transfer(serverID: "s1"), plan: EnsureWorld.plan, attach: nil)

    private func lease(_ world: EnsureWorld, _ target: EnsureTarget = service,
                       entry: EnsureEntry = .poll) async throws -> ServiceLease {
        let outcome = await world.pool.lease(target, intent: .silent, entry: entry)
        return try XCTUnwrap(outcome.lease, "lease of \(target.role)")
    }

    func testThreeControlPurposesShareOneServiceTransport() async throws {
        let world = EnsureWorld()
        let home = try await lease(world)
        let tree = try await lease(world)
        let helpers = try await lease(world, entry: .retry)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 1, "Home read, tree poll and helpers share one transport")
        XCTAssertTrue(home.connection as AnyObject === tree.connection as AnyObject)
        XCTAssertTrue(home.connection as AnyObject === helpers.connection as AnyObject)
        let count = await world.pool.leaseCount(Self.service)
        XCTAssertEqual(count, 3)
    }

    func testTransferUsesASeparateTransportSoSFTPNeverBlocksControlReads() async throws {
        let world = EnsureWorld()
        let home = try await lease(world)
        let sftp = try await lease(world, Self.transfer, entry: .tap)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
        XCTAssertFalse(home.connection as AnyObject === sftp.connection as AnyObject)
        XCTAssertNotEqual(Self.service.id, Self.transfer.id)
        // A control read while the transfer transport is busy goes on the service transport, never the transfer one.
        let read = try await lease(world)
        XCTAssertTrue(read.connection as AnyObject === home.connection as AnyObject)
    }

    func testMoreThanSixChannelsOpenASecondServiceTransport() async throws {
        let world = EnsureWorld()
        var leases: [ServiceLease] = []
        for _ in 0..<6 { leases.append(try await lease(world)) }
        var dials = await world.connector.dials
        XCTAssertEqual(dials, 1, "budget 6 fits on the first transport")
        leases.append(try await lease(world))
        dials = await world.connector.dials
        XCTAssertEqual(dials, 2, "the 7th channel opens a second service transport instead of failing (M7, M93)")
        XCTAssertFalse(leases[6].connection as AnyObject === leases[0].connection as AnyObject)
        XCTAssertEqual(LeasePolicy().channelBudget, 6)
    }

    func testForegroundIdleTTLClosesTheServiceTransportAfter30s() async throws {
        let world = EnsureWorld()
        let first = try await lease(world)
        let second = try await lease(world)
        await first.release()
        await second.release()
        await second.release() // idempotent
        let connection = try await XCTUnwrapAsync(await world.connector.connections.first)
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(29))
        await settle()
        var closed = await connection.closed
        XCTAssertFalse(closed, "inside the 30 s idle window")
        let reused = try await lease(world)
        await reused.release()
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(29))
        await settle()
        closed = await connection.closed
        XCTAssertFalse(closed, "a new lease restarts the window")
        world.clock.advance(by: .seconds(4)) // 30 s + 10 % leeway
        await eventually { await connection.closed }
        let live = await world.pool.liveTargets()
        XCTAssertFalse(live.contains(Self.service.id))
        XCTAssertEqual(LeasePolicy().serviceIdleForeground, .seconds(30))
        XCTAssertEqual(LeasePolicy().transferIdleForeground, .seconds(15))
    }

    func testBackgroundClosesIdleTransportsAtOnceButKeepsAnActiveWriteLease() async throws {
        let world = EnsureWorld()
        let home = try await lease(world)
        let write = try await lease(world, Self.transfer, entry: .tap)
        await home.release()
        let connections = await world.connector.connections
        XCTAssertEqual(connections.count, 2)
        let service = connections[0]
        let transfer = connections[1]
        world.lifecycle.set(.background)
        await eventually { await service.closed }
        await settle()
        var closed = await transfer.closed
        XCTAssertFalse(closed, "an in-flight atomic save keeps its transport inside the background grace")
        await write.release()
        await eventually { await transfer.closed }
        closed = await transfer.closed
        XCTAssertTrue(closed, "0 s background TTL: released in the background closes at once")
    }

    private func settle() async {
        for _ in 0..<200 { await Task.yield() }
    }
}

func eventually(
    _ message: String = "condition", file: StaticString = #filePath, line: UInt = #line,
    _ condition: @Sendable () async -> Bool
) async {
    for _ in 0..<2000 {
        if await condition() { return }
        await Task.yield()
    }
    XCTFail("timed out waiting for \(message)", file: file, line: line)
}
