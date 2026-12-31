import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import XCTest

/// PW-D2 (#979): `.poll` reuse is self-proving (M3); `.foreground` still probes (#860); a path change probes the
/// visible tab within 5 s and leaves the others suspect (#860).
final class PollAndPathTests: XCTestCase {
    private static func probes(_ connection: FakeChainConnection) async -> Int {
        await connection.commands.filter { $0 == .exec("true") }.count
    }

    func testPollEntrySkipsPreProbeWhileForegroundStillProbes() async throws {
        let world = EnsureWorld()
        let target = EnsureTarget(role: .service(serverID: "s1"), plan: EnsureWorld.plan, attach: nil)
        let first = await world.ensure(target, .silent, .poll).value
        XCTAssertEqual(first.connected?.reused, false)
        let connection = try await XCTUnwrapAsync(await world.connector.connections.first)
        await connection.answerProbes()
        for _ in 0..<3 {
            let again = await world.ensure(target, .silent, .poll).value
            XCTAssertEqual(again.connected?.reused, true)
        }
        var probes = await Self.probes(connection)
        XCTAssertEqual(probes, 0, "a poll's read is its own probe: no exec(\"true\") before it")
        let back = await world.ensure(target, .silent, .foreground).value
        XCTAssertEqual(back.connected?.reused, true)
        probes = await Self.probes(connection)
        XCTAssertEqual(probes, 1, "a real return to the front still probes (#860)")
        XCTAssertEqual(EnsureEntry.poll.code, "poll")
        XCTAssertFalse(EnsureEntry.poll.overridesDisconnect)
        // A dead transport under a poll: the read fails, the lease reports it, and the next poll redials.
        let lease = try await XCTUnwrapAsync(await world.pool.lease(target, intent: .silent, entry: .poll).lease)
        await connection.fail(with: ConnectFailure(hop: .target, stage: .channel, cause: .closed))
        do {
            _ = try await lease.connection.exec("tmux ls")
            XCTFail("dead transport")
        } catch {}
        await lease.release()
        let redial = await world.ensure(target, .silent, .poll).value
        XCTAssertEqual(redial.connected?.reused, false)
        let dials = await world.connector.dials
        XCTAssertEqual(dials, 2)
    }

    func testPathChangeProbesVisibleTabWithin5s() async throws {
        let world = EnsureWorld()
        let visible = EnsureWorld.target("tab-1", attach: EnsureWorld.terminal)
        let hidden = EnsureWorld.target("tab-2", attach: EnsureWorld.work)
        _ = await world.ensure(visible, .interactive, .restore).value
        _ = await world.ensure(hidden, .interactive, .restore).value
        await world.pool.setVisibleSession("tab-1")
        let connections = await world.connector.connections
        let front = connections[0]
        let back = connections[1]
        await back.answerProbes()
        let started = world.clock.uptime
        await world.pool.pathChanged()
        let elapsed = world.clock.uptime - started
        XCTAssertLessThanOrEqual(elapsed, .seconds(5))
        var frontProbes = await front.livenessProbes
        var backProbes = await back.livenessProbes
        XCTAssertEqual(frontProbes, 1, "the visible tab is probed at once")
        XCTAssertEqual(backProbes, 0, "others are only marked suspect")
        var suspect = await world.pool.isSuspect(hidden.id)
        XCTAssertTrue(suspect)
        // The suspect tab probes on its next use, even on a switch that normally reuses without one.
        let switched = await world.ensure(hidden, .interactive, .switchTo).value
        XCTAssertEqual(switched.connected?.reused, true)
        let switchProbes = await Self.probes(back)
        XCTAssertEqual(switchProbes, 1)
        suspect = await world.pool.isSuspect(hidden.id)
        XCTAssertFalse(suspect)

        // A visible tab whose probe never answers is torn down within the 5 s bound.
        await front.holdLivenessProbe()
        let task = Task { await world.pool.pathChanged() }
        let hung = world.clock.uptime
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(5))
        await task.value
        XCTAssertLessThanOrEqual(world.clock.uptime - hung, .seconds(5))
        let closed = await front.closed
        XCTAssertTrue(closed)
        let live = await world.pool.liveTargets()
        XCTAssertFalse(live.contains("tab-1"))
        frontProbes = await front.livenessProbes
        backProbes = await back.livenessProbes
        XCTAssertEqual(frontProbes, 2)
        XCTAssertEqual(backProbes, 0)
    }

    func testLivenessIsAppliedPerClassAndFollowsVisibility() async throws {
        let power = FakePowerStateSource()
        let world = EnsureWorld(power: power)
        _ = await world.ensure(EnsureWorld.target("tab-1"), .interactive, .restore).value
        _ = try await XCTUnwrapAsync(await world.pool.lease(ServiceLeaseTests.service, intent: .silent, entry: .poll).lease)
        let connections = await world.connector.connections
        await world.pool.setVisibleSession("tab-1")
        var tab = await connections[0].livenessApplied.last
        let service = await connections[1].livenessApplied.last
        XCTAssertEqual(tab, TransportLiveness(keepaliveSeconds: 30, tcpDropSeconds: 20))
        XCTAssertEqual(service, TransportLiveness(keepaliveSeconds: 0, tcpDropSeconds: 20))
        power.set(PowerStateSnapshot(isExpensiveNetwork: true))
        await eventually { await connections[0].livenessApplied.last?.keepaliveSeconds == 60 }
        await world.pool.setVisibleSession(nil)
        tab = await connections[0].livenessApplied.last
        XCTAssertEqual(tab, TransportLiveness(keepaliveSeconds: 120, tcpDropSeconds: 45))
    }
}
