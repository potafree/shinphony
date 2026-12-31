@testable import AppCore
import Foundation
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

/// #979 PW-C2 (P1-1, M9): the registry is the app's one owner of background time. One `begin` per background
/// cycle, ended at the 25 s grace deadline (never left for the OS ~30 s expiry), and the single deadline it
/// announces is what the expiry warning is scheduled from.
final class RegistryBackgroundOwnerTests: XCTestCase {
    private func connected(
        _ count: Int, settings: BackgroundKeepAliveSettings = BackgroundKeepAliveSettings()
    ) async -> (World, [String]) {
        let world = World()
        world.settings.set(settings)
        _ = await world.registry.restore(connect: false)
        var ids: [String] = []
        for _ in 0..<count { ids.append(await world.open(World.prod, entry: .restore).id) }
        return (world, ids)
    }

    private func settle() async {
        for _ in 0..<2_000 { await Task.yield() }
    }

    func testExactlyOneBackgroundTaskPerCycle() async {
        let (world, ids) = await connected(3, settings: BackgroundKeepAliveSettings(scope: .all))
        for cycle in 1...3 {
            await world.registry.phaseChanged(.inactive)
            await world.registry.phaseChanged(.background)
            // Policy re-evaluations inside one cycle never begin a second task.
            await world.registry.settingsChanged()
            await world.registry.setPinnedForBackground(ids[0], cycle % 2 == 1)
            await world.registry.phaseChanged(.background)
            await settle()
            XCTAssertEqual(world.background.begins, cycle, "exactly one begin in cycle \(cycle)")
            XCTAssertEqual(world.background.graces.count, cycle, "one grace deadline per cycle")
            await world.registry.phaseChanged(.inactive)
            await world.registry.phaseChanged(.active)
            await settle()
            XCTAssertEqual(world.background.ends, cycle, "the cycle's one task is ended on return")
            XCTAssertEqual(world.background.returns, cycle)
        }
    }

    func testTaskEndsAtGraceNotAtOSExpiry() async {
        let (world, _) = await connected(1)
        await world.registry.phaseChanged(.background)
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(24))
        await settle()
        XCTAssertEqual(world.background.ends, 0, "still inside the 25 s grace")
        world.clock.advance(by: .seconds(1))
        await eventually("ended at the grace deadline") { world.background.ends == 1 }
        // The OS expiry handler firing later (≈30 s) finds nothing left to end.
        world.background.expire()
        world.clock.advance(by: .seconds(5))
        await settle()
        XCTAssertEqual(world.background.ends, 1, "the task is never held until the OS expiry")
        XCTAssertEqual(world.background.begins, 1)
    }

    func testWarningFiresLeadTimeBeforeSingleDeadline() async {
        let (world, ids) = await connected(2, settings: BackgroundKeepAliveSettings(scope: .all, notificationsEnabled: true))
        await world.registry.phaseChanged(.background)
        await eventually("grace announced") { world.background.graces.count == 1 }
        let grace = world.background.graces[0]
        XCTAssertEqual(grace.duration, .seconds(25), "the registry's one deadline")
        XCTAssertEqual(grace.keptSessionIDs, ids)
        XCTAssertTrue(grace.notificationsEnabled)
        XCTAssertEqual(grace.warningDelay(leadTime: .seconds(10)), .seconds(15), "M9: warn at t = 15 s, not 25 s")
        XCTAssertEqual(grace.warningDelay(leadTime: .seconds(40)), .zero, "a lead longer than the grace warns at once")
    }

    func testNothingKeptAnnouncesNoGraceAndBeginsNoTask() async {
        let (world, _) = await connected(2, settings: BackgroundKeepAliveSettings(scope: .pinned))
        await world.registry.phaseChanged(.background)
        await settle()
        XCTAssertEqual(world.background.begins, 0)
        XCTAssertEqual(world.background.graces.count, 0)
        await world.registry.phaseChanged(.active)
        await settle()
        XCTAssertEqual(world.background.returns, 1, "the return still clears any warning")
    }

    func testTaskEndsAsSoonAsTheKeptSessionsHaveWoundDown() async {
        let (world, ids) = await connected(2)
        await world.registry.phaseChanged(.background)
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(3))
        await settle()
        // The one kept session (the most recent) drops by itself: nothing in scope is left to keep alive.
        world.sources.last(ids[1])?.end(.disconnected)
        await eventually("ended early") { world.background.ends == 1 }
        let sessions = await world.registry.snapshot().sessions
        XCTAssertEqual(sessions.map(\.status), [.disconnected, .disconnected], "nothing is left to die suspended")
        XCTAssertEqual(sessions.map(\.reconnectOnForeground), [false, true])
        world.clock.advance(by: .seconds(30))
        await settle()
        XCTAssertEqual(world.background.ends, 1)
    }

    func testInactiveNeverBeginsOrEndsBackgroundTime() async {
        let (world, _) = await connected(2)
        await world.registry.phaseChanged(.background)
        await settle()
        await world.registry.phaseChanged(.inactive)
        await world.registry.phaseChanged(.inactive)
        await settle()
        XCTAssertEqual(world.background.begins, 1)
        XCTAssertEqual(world.background.ends, 0, "M99: .inactive tears nothing down")
        XCTAssertEqual(world.background.returns, 0)
    }
}
