import Foundation
import ShinModels
import XCTest
@testable import Inventory

/// NR-99c: the agent state pushes tell the app, merged into the Home tree (the Dart Agents rows, B1, B7).
final class HomePushStatusTests: XCTestCase {
    private let host = "mac-mini"
    private func at(_ s: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(1_763_531_000 + s)) }

    private func tree(observedAt: Date? = nil, address: String = "t7") -> ConversationTree {
        let target = RemoteSessionTarget(manager: .hc, name: address, observedAt: observedAt, displayName: "claude-shinsoku")
        return ConversationTree.build([MachineTreeInput(
            server: ServerProfile(id: host, name: "Mac mini", host: "192.0.2.10", port: 22, username: "dev"),
            connected: true, discovered: [target])])
    }

    private func route(_ event: String, window: String = "t7") -> AgentRouteContext {
        AgentRouteContext(title: "claude-shinsoku", session: "default", thread: "th-1", route: event,
                          multiplexer: "hc", window: window, agentSession: "s-1")
    }

    private func push(_ store: AgentInventoryStore, _ event: String, _ category: String, status: String = "completed",
                      routed: Bool = true, body: String? = nil, question: String? = nil, at seconds: Int) {
        let r = routed ? route(event) : nil
        store.recordPush(host, AgentPushInput(
            hostId: host, eventId: event, status: status, project: "Shinsoku", questionText: question, agent: "claude",
            context: r, category: category, session: "s-1", at: at(seconds), body: body), planRoute: r, now: at(seconds))
    }

    private func status(_ store: AgentInventoryStore, tree: ConversationTree? = nil) -> HomePushStatusResult {
        HomePushStatus.apply(tree ?? self.tree(), views: [host: store.viewFor(host, now: at(600))])
    }

    private func row(_ result: HomePushStatusResult) -> TreeConversation? {
        result.tree.machines.first?.conversations.first { $0.target?.name == "t7" }
    }

    /// Dart: 'a tapped task_started Live Activity says Working, then the Done says Done' (tap_backlog_test.dart:61)
    func testATaskStartedSaysWorkingThenTheDoneSaysDone() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        push(store, "e1", "task_started", body: "Reindexing", at: 10)
        XCTAssertEqual(row(status(store))?.activityLabel, "Working")
        XCTAssertEqual(row(status(store))?.message, "Reindexing")
        push(store, "e2", "task_complete", body: "Reindexed 3 files", at: 20)
        XCTAssertEqual(row(status(store))?.activityLabel, "Done")
        XCTAssertEqual(row(status(store))?.message, "Reindexed 3 files")
        XCTAssertEqual(row(status(store))?.updatedAt, at(20), "the row's time is the push's")
        XCTAssertEqual(status(store).tree.machines.first?.conversations.count, 1, "B7: one row for the session")
    }

    /// Dart: 'an approval stays Approval and an error says Failed' (tap_backlog_test.dart:78)
    func testAnApprovalStaysApprovalAndAnErrorSaysFailed() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        push(store, "e1", "task_started", at: 10)
        push(store, "e2", "approval_required", status: "attention", body: "Run git push?", at: 20)
        XCTAssertEqual(row(status(store))?.activityLabel, "Approval")
        let failing = AgentInventoryStore(clock: { [self] in at(600) })
        push(failing, "e1", "task_started", at: 10)
        push(failing, "e3", "error", status: "failed", body: "Build failed", at: 30)
        XCTAssertEqual(row(status(failing))?.activityLabel, "Failed")
        XCTAssertEqual(row(status(failing))?.message, "Build failed")
    }

    /// Dart: 'needs-you-then-done: a read after the Done clears the Needs you' (pipeline_invariants_test.dart:96)
    func testNeedsYouThenDoneClearsTheNeedsYou() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        push(store, "e1", "question", status: "attention", question: "Which branch?", at: 10)
        XCTAssertEqual(status(store).needsYou.map(\.conversation.state), [.question])
        XCTAssertEqual(row(status(store))?.activityLabel, "Question", "the tree row says the kind, as Needs you does")
        push(store, "e2", "task_complete", at: 20)
        XCTAssertTrue(status(store).needsYou.isEmpty, "a later Done from the same session clears Needs you")
        XCTAssertEqual(row(status(store))?.activityLabel, "Done")
    }

    /// Dart: 'route-less approval with no Needs you in the base: shown' (pipeline_invariants_test.dart:134)
    func testARouteLessApprovalIsShownAsARowAndInNeedsYou() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        push(store, "e9", "approval_required", status: "attention", routed: false, body: "Allow?", at: 10)
        let result = status(store)
        let pushed = result.tree.machines.first?.groups.first { $0.id == HomePushStatus.pushGroupId }
        XCTAssertEqual(pushed?.conversations.map(\.activityLabel), ["Approval"])
        XCTAssertEqual(pushed?.conversations.map(\.title), ["Claude Code"], "titled with its agent, never the computer")
        XCTAssertEqual(pushed?.conversations.map(\.message), ["Allow?"])
        XCTAssertEqual(pushed?.label, HomePushStatus.pushGroupLabel)
        XCTAssertEqual(result.needsYou.count, 1)
    }

    /// Dart: 'route-less Live Activity over a read: one row per session' (pipeline_invariants_test.dart:119)
    func testARouteLessLiveActivityOverAReadIsOneRowPerSession() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        let read = AgentConversation(
            id: "c_t7", title: "claude-shinsoku", mux: "hc", agent: "claude", state: .working, stateSource: .hook,
            since: at(5), route: route("e0"), session: "default", window: "t7", agentSession: "s-1")
        store.setLive(host, AgentInventory(hostId: host, generatedAt: at(6), conversations: [read]))
        push(store, "e9", "task_complete", routed: false, at: 10)
        let result = status(store)
        XCTAssertEqual(result.tree.machines.first?.conversations.count, 1, "the read's row only, no second row")
        XCTAssertEqual(row(result)?.activityLabel, "Done")
    }

    /// A newer discovery read wins over an older push (the push is a fact with a time, not a claim).
    func testANewerReadWinsOverAnOlderPush() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        push(store, "e1", "task_started", at: 10)
        var read = tree(observedAt: at(30))
        read.machines[0].groups[0].conversations[0].activity = "idle"
        XCTAssertEqual(row(status(store, tree: read))?.activityLabel, "Idle")
    }

    /// No push: the tree is unchanged and nothing needs the person.
    func testNoPushLeavesTheTreeAlone() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        let result = status(store)
        XCTAssertEqual(result.tree.machines.first?.groups.map(\.id), tree().machines.first?.groups.map(\.id))
        XCTAssertTrue(result.needsYou.isEmpty)
    }

    /// (b) An hc target without OSC 7501 status (activity == nil) never blocks a push even if created_ms is later.
    func testHcTargetWithoutStatusNeverOverwritesPushStatus() {
        let store = AgentInventoryStore(clock: { [self] in at(600) })
        push(store, "e1", "approval_required", status: "attention", body: "Allow git push?", at: 20)
        let target = RemoteSessionTarget(
            manager: .hc,
            name: "t7",
            activity: nil,
            observedAt: at(30),
            hcCoreId: "core1",
            hcCreatedMs: Int(at(30).timeIntervalSince1970 * 1000),
            displayName: "claude-shinsoku"
        )
        let base = ConversationTree.build([MachineTreeInput(
            server: ServerProfile(id: host, name: "Mac mini", host: "192.0.2.10", port: 22, username: "dev"),
            connected: true,
            discovered: [target]
        )])
        let merged = status(store, tree: base)
        XCTAssertEqual(row(merged)?.activityLabel, "Approval")
        XCTAssertEqual(row(merged)?.message, "Allow git push?")
    }
}
