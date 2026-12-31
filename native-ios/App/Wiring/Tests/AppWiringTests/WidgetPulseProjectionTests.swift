import Foundation
import Inventory
import ShinModels
import ShinShared
import XCTest
@testable import AppWiring

final class WidgetPulseProjectionTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_000)

    private func row(_ id: String, _ status: String, agent: String = "claude", time: Int = 0) -> TreeConversation {
        .init(id: id, title: id, agent: agent, activity: status, updatedAt: Date(timeIntervalSince1970: TimeInterval(time)))
    }

    private func host(_ id: String, _ rows: [TreeConversation]) -> TreeMachine {
        .init(server: .init(id: id, name: id, host: "example.test", port: 22, username: "test"),
              connected: true, stateLabel: "", groups: [.init(id: "g", label: "Group", kind: .other, conversations: rows)])
    }

    func testProjectionSortsHostsByUrgencyAndCapsAtThree() {
        let tree = ConversationTree(machines: [
            host("working", [row("1", "working")]), host("quiet", []),
            host("failed", [row("2", "failed")]), host("urgent", [row("3", "approval")])
        ])
        let snapshot = WidgetPulseProjection.build(tree: tree, needsYou: [], privateMode: false, now: now)
        XCTAssertEqual(snapshot.hosts.map(\.hostId), ["urgent", "failed", "working"])
        XCTAssertEqual(snapshot.totalNeedsYou, 1)
        XCTAssertEqual(snapshot.totalFailed, 1)
        XCTAssertEqual(snapshot.totalWorking, 1)
    }

    func testProjectionSortsItemsByUrgencyAndCapsAtFour() {
        let ended = TreeConversation(id: "ended", title: "Exited", target: .init(manager: .hc, name: "ended", hcState: "finished"),
                                     agent: "codex", activity: "working", updatedAt: now)
        let tree = ConversationTree(machines: [host("studio", [
            row("done", "done", time: 80), row("working", "working", time: 70),
            row("failed", "failed", time: 60), row("old", "question", time: 10),
            row("new", "approval", time: 20), ended
        ])])
        let duplicate = AgentEntry(conversation: .init(id: "new", title: "Push duplicate", state: .approval),
                                   hostId: "studio", hostName: "studio")
        let snapshot = WidgetPulseProjection.build(tree: tree, needsYou: [duplicate], privateMode: false, now: now)
        XCTAssertEqual(snapshot.items.map(\.title), ["new", "old", "failed", "working"])
        XCTAssertEqual(snapshot.totalCompleted, 1)
        XCTAssertEqual(snapshot.totalWorking, 1)
        XCTAssertEqual(snapshot.totalNeedsYou, 2)
        XCTAssertEqual(Set(snapshot.items.map(\.id)).count, 4)
    }

    func testProjectionPrivateModeEmitsCountsAndHostsWithZeroItems() {
        let entry = AgentEntry(conversation: .init(id: "push", title: "Hidden", agent: "codex", state: .approval),
                               hostId: "studio", hostName: "studio")
        let tree = ConversationTree(machines: [host("studio", [row("working", "working")])])
        let snapshot = WidgetPulseProjection.build(tree: tree, needsYou: [entry], privateMode: true, now: now)
        XCTAssertTrue(snapshot.privateMode)
        XCTAssertTrue(snapshot.items.isEmpty)
        XCTAssertEqual(snapshot.hosts.first?.name, "studio")
        XCTAssertEqual(snapshot.totalWorking, 1)
        XCTAssertEqual(snapshot.totalNeedsYou, 1)
    }

    func testProjectionEmptyTreeProducesAllQuietSnapshot() {
        let snapshot = WidgetPulseProjection.build(tree: .init(), needsYou: [], privateMode: false, now: now)
        XCTAssertTrue(snapshot.hosts.isEmpty)
        XCTAssertTrue(snapshot.items.isEmpty)
        XCTAssertEqual([snapshot.totalWorking, snapshot.totalNeedsYou, snapshot.totalFailed, snapshot.totalCompleted], [0, 0, 0, 0])
        XCTAssertEqual(snapshot.updatedAt, 1_000)
    }

    func testProjectionMapsAllSixAgentCodes() {
        for agent in ["claude", "codex", "agy", "dsh", "pi", "omp"] {
            let tree = ConversationTree(machines: [host("studio", [row("name", "working", agent: agent)])])
            XCTAssertEqual(WidgetPulseProjection.build(tree: tree, needsYou: [], privateMode: false, now: now).items.first?.agent, agent)
        }
    }
}
