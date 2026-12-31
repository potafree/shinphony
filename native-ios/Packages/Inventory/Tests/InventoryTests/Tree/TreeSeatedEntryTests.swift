import Foundation
import XCTest
@testable import Inventory
import ShinModels

final class TreeSeatedEntryTests: XCTestCase {
    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func target(_ name: String, activity: String?) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: name, activity: activity, hcCoreId: "core1", hcCreatedMs: 100,
            hcSpace: "Shinphony", hcSpaceId: "sp1", displayName: name)
    }

    private func machine(_ id: String, _ name: String, _ targets: [RemoteSessionTarget]) -> TreeMachine {
        ConversationTree.build([
            MachineTreeInput(server: ServerProfile(id: id, name: name, host: "192.0.2.10", port: 22, username: "dev"), connected: true, discovered: targets),
        ]).machines[0]
    }

    func testHostWithInventoryListsThemAndAddsUnknownOpenTabs() {
        let store = AgentInventoryStore()
        store.setLive("capture-prod", AgentInventory(
            hostId: "capture-prod", generatedAt: at(1763200000),
            conversations: [
                AgentConversation(
                    id: "c_hc", title: "fix tap routing", mux: "hc",
                    state: .working, stateSource: .hook, since: at(1763199990),
                    session: "claude-main", window: "t1jv"),
            ]))
        let m = machine("capture-prod", "Production", [
            target("t1jv", activity: "working"),
            target("t9zz", activity: "idle"),
        ])
        let entries = buildTreeSeatedEntries(machines: [m], store: store)
        XCTAssertEqual(entries.map(\.id), ["c_hc", target("t9zz", activity: nil).identity])
        XCTAssertEqual(entries.first?.conversation.stateSource, .hook)
        XCTAssertEqual(entries.first?.tree?.target?.name, "t1jv")
        XCTAssertEqual(entries.last?.conversation.state, .unknown)
    }

    func testOldHookListsTreeRowsAsCoarseOnes() {
        let entries = buildTreeSeatedEntries(
            machines: [machine("capture-prod", "Production", [
                target("t1jv", activity: "working"),
                target("t2ab", activity: "blocked"),
            ])],
            store: AgentInventoryStore())
        XCTAssertEqual(entries.count, 2)
        for entry in entries {
            XCTAssertEqual(entry.conversation.stateSource, .mux)
            XCTAssertEqual(entry.conversation.coarse, true)
            XCTAssertTrue(["Working", "Done", "Idle"].contains(entry.conversation.stateWord))
            XCTAssertNotNil(entry.tree)
        }
        XCTAssertEqual(entries.first?.conversation.stateWord, "Working")
        XCTAssertEqual(entries.last?.conversation.stateWord, "Idle")
    }
}
