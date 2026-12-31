import Foundation
import XCTest
@testable import Inventory

final class PushLifecycleTests: XCTestCase {
    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func inventory(_ hostId: String, _ rows: [AgentConversation], at seconds: Int = 1763200000) -> AgentInventory {
        AgentInventory(hostId: hostId, generatedAt: at(seconds), conversations: rows)
    }

    private func row(
        _ id: String, state: AgentState = .idle, source: AgentStateSource = .hook, mux: String = "hc",
        event: String? = nil, session: String? = "t1", at seconds: Int = 1763199990
    ) -> AgentConversation {
        AgentConversation(
            id: id, title: id, mux: mux, agent: "claude", state: state, stateSource: source,
            since: at(seconds),
            route: event.map { AgentRouteContext(title: id, session: session ?? "", thread: $0, route: $0, multiplexer: mux) },
            session: session
        )
    }

    private func route(_ event: String, title: String = "", session: String = "t1") -> AgentRouteContext {
        AgentRouteContext(title: title, session: session, thread: event, route: event, multiplexer: "hc")
    }

    private func tap(
        hostId: String = "h", eventId: String = "e_1", status: String = "attention",
        context: AgentRouteContext? = nil, question: String? = nil, project: String? = nil
    ) -> AgentPushInput {
        AgentPushInput(
            hostId: hostId, eventId: eventId, status: status, project: project,
            questionText: question, context: context
        )
    }

    private func entry(_ conversation: AgentConversation, hostName: String = "Mac mini") -> AgentEntry {
        AgentEntry(conversation: conversation, hostId: "h", hostName: hostName)
    }

    func testA3UnmatchedPushUnderBaseShowsOnceAndLeavesAtNextBase() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setLive("h", inventory("h", [row("c_1", event: "e_1")], at: 1763199000))
        let r = route("e_2", title: "reindex", session: "t2")
        let pushed = store.recordPush("h", tap(eventId: "e_2", context: r), planRoute: r, now: at(1763200000))
        XCTAssertTrue(store.conversationsFor("h").map(\.id).contains(pushed.id))
        store.setLive("h", inventory("h", [row("c_1", event: "e_1")], at: 1763200010))
        XCTAssertEqual(store.conversationsFor("h").map(\.id), ["c_1"])
    }

    func testA7PushAndBaseRowForOnePaneAreOneRow() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setLive("h", inventory("h", [row("c_1", event: "e_1")], at: 1763199000))
        let r = route("e_1", title: "fix tap routing")
        store.recordPush("h", tap(eventId: "e_1", context: r), planRoute: r, now: at(1763200000))
        let rows = store.conversationsFor("h")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows[0].needsYou)
    }

    func testA8OutOfOrderPushCannotRewindRowSince() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        let r = route("e_1")
        store.recordPush("h", tap(eventId: "e_1", context: r), planRoute: r, now: at(1763200000))
        store.recordPush("h", tap(eventId: "e_1", status: "completed", context: r), planRoute: r, now: at(1763199000))
        let row = store.conversationsFor("h")[0]
        XCTAssertEqual(row.since, at(1763200000))
        XCTAssertEqual(row.state, .approval)
    }

    func testA6RemovedHostKeepsNoRowsAndNoTombstones() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.recordPush("h", tap())
        store.recordPush("other", tap(hostId: "other"))
        store.retainHosts(["other"])
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
        XCTAssertEqual(store.hostCount, 1)
        let r = route("e_1")
        store.recordPush("h", tap(context: r), planRoute: r, now: at(1763200000))
        XCTAssertEqual(store.conversationsFor("h").count, 1)
    }

    func testB1TapThatFoundNoSessionRemovesPushedRowForGood() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        let r = route("e_1", title: "fix tap routing")
        let pushed = store.recordPush("h", tap(context: r), planRoute: r, now: at(1763200000))
        store.markSessionGone("h", pushed, now: at(1763200010))
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
        store.recordPush("h", tap(eventId: "e_0", context: r), planRoute: r, now: at(1763199990))
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
        let again = store.recordPush("h", tap(eventId: "e_2", context: r), planRoute: r, now: at(1763200100))
        XCTAssertEqual(store.conversationsFor("h").map(\.id), [again.id])
    }

    func testB1RowGoneFromViewInSameEvent() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        let pushed = store.recordPush("h", tap(), now: at(1763200000))
        XCTAssertEqual(store.conversationsFor("h").count, 1)
        store.markSessionGone("h", pushed, now: at(1763200000))
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
    }

    func testB2LaterPushForPaneNotAskedRemovesNeedsYou() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        let r = route("e_1")
        store.recordPush("h", tap(eventId: "e_1", context: r), planRoute: r, now: at(1763200000))
        XCTAssertTrue(store.conversationsFor("h")[0].needsYou)
        store.recordPush("h", tap(eventId: "e_2", status: "completed", context: r), planRoute: r, now: at(1763200010))
        let row = store.conversationsFor("h")[0]
        XCTAssertFalse(row.needsYou)
        XCTAssertEqual(row.state, .done)
    }

    func testB3PushOnlyNeedsYouRowLeaves2hAfterSince() {
        var now = at(1763200000)
        let store = AgentInventoryStore(clock: { now })
        let r = route("e_1")
        store.recordPush("h", tap(context: r), planRoute: r, now: at(1763200000))
        now = at(1763200000).addingTimeInterval(119 * 60)
        XCTAssertEqual(store.conversationsFor("h").count, 1)
        now = at(1763200000).addingTimeInterval(agentPushNeedsYouTTL)
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
    }

    func testB3DonePushRowIsRecordNotClaimAndStays() {
        var now = at(1763200000)
        let store = AgentInventoryStore(clock: { now })
        let r = route("e_1")
        store.recordPush("h", tap(status: "completed", context: r), planRoute: r, now: at(1763200000))
        now = at(1763200000).addingTimeInterval(3 * 3600)
        XCTAssertEqual(store.conversationsFor("h").count, 1)
    }

    func testB5UntargetedPushIsHostAndSessionListNoTitle() {
        let row = agentConversationFromPush(
            tap(question: "Which?", project: "Shinphony"), now: at(1763200000))
        XCTAssertNil(row.route)
        XCTAssertTrue(row.titleIsHost)
        // NR-99c round 2: titled with its agent (none named here), never the computer; the note is the question.
        XCTAssertEqual(entry(row).title, "Agent")
        XCTAssertEqual(entry(row).line, "Which?")
        let routed = agentConversationFromPush(
            tap(context: route("e_1", title: "fix tap routing")),
            planRoute: route("e_1", title: "fix tap routing"), now: at(1763200000))
        XCTAssertFalse(routed.titleIsHost)
        XCTAssertEqual(routed.title, "fix tap routing")
    }

    func testB6CountIsNeedsYouRowsAcrossHosts() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.recordPush("a", tap(hostId: "a", eventId: "e_1"))
        store.recordPush("b", tap(hostId: "b", eventId: "e_2", status: "completed"))
        let rows = ["a", "b"].flatMap { store.conversationsFor($0) }
        XCTAssertEqual(rows.filter(\.asksForUser).count, 1)
    }

    func testC2PairAnnouncedOnceEvenAfterRowLeavesAndReturns() {
        let watcher = NeedsYouWatcher()
        let waiting = row("c_1", state: .question)
        XCTAssertNil(watcher.observe([entry(waiting)]))
        let announced = row("c_1", state: .question, at: 1763200009)
        XCTAssertNotNil(watcher.observe([entry(announced)]))
        XCTAssertNil(watcher.observe([]))
        XCTAssertFalse(watcher.hasUnseen)
        XCTAssertNil(watcher.observe([entry(announced)]))
    }

    func testC4RowThatLeavesStopsBeingUnseen() {
        let watcher = NeedsYouWatcher()
        XCTAssertNil(watcher.observe([]))
        let waiting = row("c_1", state: .question)
        XCTAssertNotNil(watcher.observe([entry(waiting)]))
        XCTAssertTrue(watcher.hasUnseen)
        XCTAssertNil(watcher.observe([]))
        XCTAssertFalse(watcher.hasUnseen)
    }
}
