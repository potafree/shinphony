@testable import AppCore
import Foundation
import ShinModels
import XCTest

final class RegistryChipTests: XCTestCase {
    private func parentWithChip() async -> (World, OpenSession) {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let parent = await world.open(World.prod, hc("t1jv", created: 1, event: "event"))
        await world.registry.showHelperChip(on: parent.id, helper: hc("t1mn", created: 2, event: "event"))
        return (world, parent)
    }

    private func settle() async {
        for _ in 0..<2_000 { await Task.yield() }
    }

    func testTheChipOpensTheHelperWithoutASecondHelperSession() async {
        let (world, parent) = await parentWithChip()
        var shown = await world.session(parent.id)
        XCTAssertEqual(shown.helperChip?.name, "t1mn")
        XCTAssertNil(shown.helperChip?.notificationEvent, "the chip keeps the terminal, not the one-shot event")
        let helper = await world.registry.openHelperChip(of: parent.id)
        var snapshot = await world.registry.snapshot()
        shown = await world.session(parent.id)
        XCTAssertNil(shown.helperChip)
        XCTAssertEqual(snapshot.sessions.count, 2)
        XCTAssertEqual(snapshot.activeID, helper?.id)
        XCTAssertEqual(helper?.target?.name, "t1mn")
        XCTAssertNil(helper?.target?.notificationEvent)
        XCTAssertEqual(helper?.status, .connected)

        let nothing = await world.registry.openHelperChip(of: parent.id)
        XCTAssertNil(nothing, "a chip opens once")
        await world.registry.showHelperChip(on: parent.id, helper: hc("t1mn", created: 2, event: "later"))
        let again = await world.registry.openHelperChip(of: parent.id)
        snapshot = await world.registry.snapshot()
        XCTAssertEqual(again?.id, helper?.id)
        XCTAssertEqual(snapshot.sessions.count, 2, "the helper is open once (D13)")
    }

    func testTheChipDismissesAfterEightSecondsOrOnInput() async {
        let (world, parent) = await parentWithChip()
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(7))
        await settle()
        var shown = await world.session(parent.id)
        XCTAssertNotNil(shown.helperChip)
        world.clock.advance(by: .seconds(1))
        await eventually("timed out") { await world.session(parent.id).helperChip == nil }

        await world.registry.showHelperChip(on: parent.id, helper: hc("t1mn", created: 2))
        shown = await world.session(parent.id)
        XCTAssertNotNil(shown.helperChip)
        await world.registry.terminal(of: parent.id)?.send("x")
        await eventually("typed away") { await world.session(parent.id).helperChip == nil }

        await world.registry.showHelperChip(on: parent.id, helper: hc("t1mn", created: 2))
        await world.registry.dismissHelperChip(of: parent.id)
        shown = await world.session(parent.id)
        XCTAssertNil(shown.helperChip)
        world.clock.advance(by: .seconds(60))
        await settle()
        await world.registry.showHelperChip(on: "gone", helper: hc("t1mn", created: 2))
        await world.registry.showHelperChip(on: parent.id, helper: tmux("-bad"))
        shown = await world.session(parent.id)
        XCTAssertNil(shown.helperChip, "an invalid helper is not offered")
    }

    func testANewChipReplacesTheOldOneAndRestartsItsTime() async {
        let (world, parent) = await parentWithChip()
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(6))
        await world.registry.showHelperChip(on: parent.id, helper: hc("t1zz", created: 3))
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(6))
        await settle()
        let shown = await world.session(parent.id)
        XCTAssertEqual(shown.helperChip?.name, "t1zz")
        world.clock.advance(by: .seconds(2))
        await eventually("timed out") { await world.session(parent.id).helperChip == nil }
    }
}
