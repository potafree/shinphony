import Foundation
import XCTest
@testable import Inventory
import ShinModels

final class TreeRefreshTests: XCTestCase {
    private func hc(_ name: String) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: name, hcCoreId: "core1", hcCreatedMs: 100,
            hcSpace: "Shinphony", hcSpaceId: "sp1", displayName: "Claude Code — Shinphony")
    }

    func testTreeRefreshGateNeverPollsWhileHidden() {
        let fixed = Date(timeIntervalSince1970: 1762951200)
        let gate = TreeRefreshGate(interval: 5, clock: { fixed })
        XCTAssertEqual(gate.shouldPoll, false)
        XCTAssertEqual(gate.begin(), false)
        gate.visible = true
        XCTAssertEqual(gate.begin(), true)
    }

    func testTreeRefreshGateThrottlesToOnePollPerIntervalAndOneInFlight() {
        var now = Date(timeIntervalSince1970: 1762951200)
        let gate = TreeRefreshGate(interval: 5, clock: { now })
        gate.visible = true
        XCTAssertEqual(gate.begin(), true)
        XCTAssertEqual(gate.begin(), false)
        gate.end()
        XCTAssertEqual(gate.begin(), false)
        now = now.addingTimeInterval(5)
        XCTAssertEqual(gate.begin(), true)
        gate.end()
        gate.allowNow()
        XCTAssertEqual(gate.begin(), true)
    }

    func testTreeRefreshGateHiddenTreeStopsPollingAfterInterval() {
        var now = Date(timeIntervalSince1970: 1762951200)
        let gate = TreeRefreshGate(interval: 5, clock: { now })
        gate.visible = true
        XCTAssertTrue(gate.begin())
        gate.end()
        gate.visible = false
        now = now.addingTimeInterval(300)
        XCTAssertEqual(gate.shouldPoll, false)
    }

    func testTreePollerPollsOnlyActiveMachine() async {
        var calls: [String] = []
        let poller = ConversationTreePoller(discoverer: { spec in
            calls.append(spec.serverId)
            return TreeDiscovery()
        })
        func spec(_ id: String, connected: Bool = true) -> TreeMachineSpec {
            TreeMachineSpec(server: ServerProfile(id: id, name: id, host: "192.0.2.10", port: 22, username: "dev"), connected: connected)
        }
        await poller.updateMachines(
            [spec("mac-mini"), spec("demo-project"), spec("lab", connected: false)],
            activeServerId: "demo-project")
        await poller.show()
        XCTAssertEqual(calls, ["demo-project"])
        XCTAssertEqual(poller.visible, true)
        await poller.refresh(force: true)
        XCTAssertEqual(calls, ["demo-project", "demo-project"])
        poller.hide()
        XCTAssertEqual(poller.visible, false)
        await poller.refresh(force: true)
        XCTAssertEqual(calls.count, 2)
    }

    func testTreePollerFailedPollKeepsLastSnapshotAndReportsError() async {
        var fail = false
        let poller = ConversationTreePoller(discoverer: { _ in
            fail
                ? TreeDiscovery(failure: "Could not reach")
                : TreeDiscovery(targets: [RemoteSessionTarget(
                    manager: .hc, name: "t1jv", hcCoreId: "core1", hcCreatedMs: 100,
                    hcSpace: "Shinphony", hcSpaceId: "sp1",
                    displayName: "Claude Code — Shinphony")])
        })
        await poller.updateMachines(
            [TreeMachineSpec(server: ServerProfile(id: "mac-mini", name: "mac-mini", host: "192.0.2.10", port: 22, username: "dev"), connected: true)],
            activeServerId: "mac-mini")
        await poller.show()
        XCTAssertEqual(poller.tree.machines[0].conversations.count, 1)
        fail = true
        await poller.refresh(force: true)
        XCTAssertEqual(poller.error(for: "mac-mini"), "Could not reach")
        XCTAssertEqual(poller.tree.machines[0].conversations.count, 1)
    }
}
