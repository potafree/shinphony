import AppCore
import Sessions
import ShinModels
import ShinKit
import XCTest

final class QuickSwitcherLivenessTests: XCTestCase {
    private let target = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1)

    private func session(status: SessionStatus = .disconnected) -> OpenSession {
        OpenSession(id: "tab", serverID: "host", title: "Tab", target: target, status: status)
    }

    private func eligible(_ session: OpenSession, _ store: HerdrTreeStore = HerdrTreeStore(),
                          servers: Set<String> = ["host"]) -> Bool {
        QuickSwitcherLiveness.evaluate(session, serverIDs: servers, treeStore: store).isEligible
    }

    func testColdJPEGAndFailedMountStayHidden() {
        XCTAssertFalse(eligible(session()))
        XCTAssertFalse(eligible(session(status: .failed)))
        XCTAssertTrue(eligible(session(status: .connecting)))
        XCTAssertTrue(eligible(session(status: .reconnecting)))
        XCTAssertFalse(eligible(session(status: .connected), servers: []))
    }

    func testGraceRetainsSuccessfulBindingsOnly() async {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let first = await world.open(World.prod, target, entry: .restore)
        let never = await world.open(World.prod, .init(manager: .hc, name: "t2", hcCoreId: "core", hcCreatedMs: 2), entry: .restore, focus: false)
        XCTAssertTrue(first.didConnectInRun)
        XCTAssertFalse(never.didConnectInRun)
        await world.registry.phaseChanged(.background)
        await world.clock.waitForSleepers(1)
        world.clock.advance(by: .seconds(25))
        await eventually("grace ended") { world.background.ends == 1 }
        let offline = await world.session(first.id)
        let cold = await world.session(never.id)
        XCTAssertEqual(offline.status, .disconnected)
        XCTAssertTrue(eligible(offline, servers: [World.prod.id]))
        XCTAssertFalse(eligible(cold, servers: [World.prod.id]))

    }

    func testExplicitDisconnectAndRebindClearRunEvidence() {
        var tab = session(status: .connected)
        tab.markBindingConnected()
        tab.status = .disconnected
        tab.userDisconnected = true
        XCTAssertFalse(eligible(tab))
        tab.userDisconnected = false
        XCTAssertFalse(eligible(tab))
        tab.markBindingConnected()
        let generation = tab.bindingGeneration
        tab.target = .init(manager: .hc, name: "t2", hcCoreId: "core", hcCreatedMs: 2)
        XCTAssertGreaterThan(tab.bindingGeneration, generation)
        XCTAssertFalse(eligible(tab))
    }

    func testStalePartialForeignAndOlderReadsCannotEnd() {
        var tab = session(status: .connected)
        tab.markBindingConnected()
        tab.status = .disconnected
        let store = HerdrTreeStore()
        let oldEpoch = store.beginEpoch()
        store.record(rows: [], for: target, serverID: "host", source: .discoveryRead, startedEpoch: store.beginEpoch())
        let finished = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1","state":"finished"}]}"#)
        store.record(rows: finished, for: target, serverID: "host", source: .discoveryRead, startedEpoch: oldEpoch)
        store.record(rows: finished, for: target, serverID: "foreign", source: .discoveryRead, startedEpoch: store.beginEpoch())
        XCTAssertTrue(eligible(tab, store))
        store.markStale(for: target, serverID: "host", startedEpoch: store.beginEpoch())
        XCTAssertTrue(eligible(tab, store))
    }

    func testExactFinishedOrReusedAddressSuppressesOldBinding() {
        let store = HerdrTreeStore()
        let rows = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1","state":"finished"}]}"#)
        store.record(rows: rows, for: target, serverID: "host", source: .discoveryRead, startedEpoch: store.beginEpoch(),
                     entries: [.init(target: target, status: nil, template: nil)])
        XCTAssertFalse(eligible(session(status: .connected), store))
        var replacement = target
        replacement.hcCreatedMs = 2
        store.record(rows: HcProvider.parseListJSON(#"{"terminals":[{"address":"t1"}]}"#),
                     for: target, serverID: "host", source: .discoveryRead, startedEpoch: store.beginEpoch(),
                     entries: [.init(target: replacement, status: nil, template: nil)])
        XCTAssertFalse(eligible(session(status: .connected), store))
    }
}
