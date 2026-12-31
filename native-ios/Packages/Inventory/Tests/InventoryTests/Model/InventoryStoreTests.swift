import Foundation
import XCTest
@testable import Inventory

final class InventoryStoreTests: XCTestCase {
    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func inventory(_ hostId: String, _ rows: [AgentConversation], at seconds: Int = 1763200000) -> AgentInventory {
        AgentInventory(hostId: hostId, generatedAt: at(seconds), conversations: rows)
    }

    private func row(
        _ id: String, state: AgentState = .idle, source: AgentStateSource = .hook, mux: String = "hc",
        session: String? = nil, window: String? = nil, event: String? = nil, parent: String? = nil,
        at seconds: Int = 1763199990, title: String? = nil, agentSession: String? = nil
    ) -> AgentConversation {
        AgentConversation(
            id: id, title: title ?? id, mux: mux, agent: "claude", state: state, stateSource: source,
            since: at(seconds), parent: parent,
            route: event.map { AgentRouteContext(title: title ?? id, session: session ?? "", thread: $0, route: $0, multiplexer: mux) },
            session: session, window: window, agentSession: agentSession
        )
    }

    private func tap(
        hostId: String = "mac-mini", eventId: String = "e_1", status: String = "attention",
        project: String? = nil, question: String? = nil, agent: String? = nil,
        context: AgentRouteContext? = nil, category: String? = nil, session: String? = nil,
        atSeconds: Int? = nil
    ) -> AgentPushInput {
        AgentPushInput(
            hostId: hostId, eventId: eventId, status: status, project: project,
            questionText: question, agent: agent, context: context, category: category,
            session: session, at: atSeconds.map { at($0) }
        )
    }

    func testPushRowTakesEventTimeOlderOrSameSecondNeedsYouDoesNotReplace() {
        var now = at(1763200100)
        let store = AgentInventoryStore(clock: { now })
        func event(_ id: String, _ status: String, _ category: String, _ seconds: Int) -> AgentPushInput {
            tap(eventId: id, status: status, category: category, session: String(repeating: "a", count: 32), atSeconds: seconds)
        }
        store.recordPush("mac-mini", event("e3", "completed", "task_started", 1763200090))
        store.recordPush("mac-mini", event("e2", "attention", "approval_required", 1763200050))
        var rows = store.viewFor("mac-mini").conversations
        XCTAssertEqual(rows[0].state, .working)
        XCTAssertEqual(rows[0].since, at(1763200090))
        store.recordPush("mac-mini", event("e4", "attention", "approval_required", 1763200090))
        XCTAssertEqual(store.viewFor("mac-mini").conversations[0].state, .working)
        store.recordPush("mac-mini", event("e5", "attention", "approval_required", 1763200095))
        rows = store.viewFor("mac-mini").conversations
        XCTAssertEqual(rows[0].state, .approval)
        now = at(1763200200)
        store.recordPush("mac-mini", event("e6", "completed", "task_complete", 1763209999))
        XCTAssertEqual(store.viewFor("mac-mini").conversations[0].since, now)
    }

    func testPushRowsShowWhileNoHostHasAnswered() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.recordPush("mac-mini", tap(project: "Shinphony"))
        let rows = store.conversationsFor("mac-mini")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].state, .approval)
        XCTAssertEqual(rows[0].directory, "Shinphony")
        XCTAssertNil(store.liveFor("mac-mini"))
    }

    func testLiveInventoryWinsOverPushRows() {
        let store = AgentInventoryStore()
        store.recordPush("h", tap(hostId: "h"), now: at(1763199990))
        store.setLive("h", inventory("h", [row("c_1")]))
        XCTAssertEqual(store.conversationsFor("h").map(\.id), ["c_1"])
    }

    func testPushNewerThanReadShownBesideIt() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200010) })
        store.setLive("h", inventory("h", [row("c_1")]))
        let pushed = store.recordPush("h", tap(hostId: "h"), now: at(1763200010))
        XCTAssertEqual(store.conversationsFor("h").map(\.id), ["c_1", pushed.id])
    }

    func testPushNewerThanLiveSnapshotMovesThatRow() {
        let store = AgentInventoryStore()
        store.setLive("h", inventory("h", [row("c_1", session: "t1", event: "e_9")], at: 1763199000))
        let route = AgentRouteContext(title: "fix tap routing", session: "t1", thread: "e_9", route: "e_9", multiplexer: "hc")
        store.recordPush("h", tap(hostId: "h", eventId: "e_9", status: "completed"), planRoute: route, now: at(1763200000))
        let rows = store.conversationsFor("h")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].state, .done)
        XCTAssertEqual(rows[0].since, at(1763200000))
    }

    func testPushOlderThanLiveSnapshotDoesNotReopenRow() {
        let store = AgentInventoryStore()
        store.setLive("h", inventory("h", [row("c_1", session: "t1", event: "e_9")], at: 1763200000))
        store.recordPush("h", tap(hostId: "h", eventId: "e_9", status: "attention"), now: at(1763199000))
        XCTAssertEqual(store.conversationsFor("h")[0].state, .idle)
    }

    func testLateOlderSnapshotCannotReplaceNewer() {
        let store = AgentInventoryStore()
        store.setLive("h", inventory("h", [row("c_2")], at: 1763200100))
        store.setLive("h", inventory("h", [row("c_1")], at: 1763200000))
        XCTAssertEqual(store.conversationsFor("h")[0].id, "c_2")
    }

    func testRepeatedPushUpdatesOwnRow() {
        let store = AgentInventoryStore()
        store.recordPush("h", tap(hostId: "h", eventId: "e_1", status: "attention"), now: at(1763199000))
        store.recordPush("h", tap(hostId: "h", eventId: "e_1", status: "completed"), now: at(1763200000))
        let rows = store.conversationsFor("h")
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].state, .done)
    }

    func testHostsKeptSeparateAndCanBeForgotten() {
        let store = AgentInventoryStore()
        store.setLive("a", inventory("a", [row("c_a")]))
        store.recordPush("b", tap(hostId: "b"))
        XCTAssertEqual(store.hostCount, 2)
        store.retainHosts(["a"])
        XCTAssertTrue(store.conversationsFor("b").isEmpty)
        XCTAssertEqual(store.conversationsFor("a").count, 1)
        store.clearHost("a")
        XCTAssertTrue(store.conversationsFor("a").isEmpty)
    }

    func testRemovedHostRetainedAgainIsReadableAgain() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200100) })
        store.setLive("h", inventory("h", [row("c_1")]))
        store.removeHost("h")
        XCTAssertNil(store.liveFor("h"))
        store.setLive("h", inventory("h", [row("c_1")]))
        XCTAssertNil(store.liveFor("h"))
        store.retainHosts(["h"])
        store.setLive("h", inventory("h", [row("c_1")]))
        XCTAssertNotNil(store.liveFor("h"))
    }

    func testSnapshotListsHostNotConnected() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["mac-mini"])
        store.setRemote("mac-mini", inventory("mac-mini", [row("c_1")], at: 1763199990), receivedAt: at(1763200000))
        let view = store.viewFor("mac-mini")
        XCTAssertEqual(view.conversations.map(\.id), ["c_1"])
        XCTAssertEqual(view.source, .relay)
        XCTAssertTrue(view.hasSnapshot)
        XCTAssertEqual(view.asOfFor("c_1"), at(1763199990))
        XCTAssertEqual(store.remoteFor("mac-mini")?.hostId, "mac-mini")
        XCTAssertEqual(store.remoteReceivedAt("mac-mini"), at(1763200000))
        XCTAssertNil(store.liveFor("mac-mini"))
    }

    func testTieGoesToLiveNewerSnapshotWins() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["h"])
        store.setLive("h", inventory("h", [row("live")], at: 1763200000))
        store.setRemote("h", inventory("h", [row("relay")], at: 1763200000), receivedAt: at(1763200000))
        XCTAssertEqual(store.viewFor("h").source, .live)
        XCTAssertEqual(store.viewFor("h").conversations[0].id, "live")
        store.setRemote("h", inventory("h", [row("relay")], at: 1763200030), receivedAt: at(1763200030))
        let view = store.viewFor("h")
        XCTAssertEqual(view.source, .relay)
        XCTAssertEqual(view.conversations[0].id, "relay")
        XCTAssertEqual(view.asOfFor("relay"), at(1763200030))
    }

    func testNewerPushMovesOneRowKeepsSnapshotTimeOnRest() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["h"])
        store.setRemote("h", inventory("h", [row("c_1", session: "t1", event: "e_9"), row("c_2")], at: 1763199000), receivedAt: at(1763199000))
        let route = AgentRouteContext(title: "fix tap routing", session: "t1", thread: "e_9", route: "e_9", multiplexer: "hc")
        store.recordPush("h", tap(hostId: "h", eventId: "e_9", status: "completed"), planRoute: route, now: at(1763200000))
        let view = store.viewFor("h")
        XCTAssertEqual(view.conversations.count, 2)
        let moved = view.conversations.first { $0.id == "c_1" }!
        XCTAssertEqual(moved.state, .done)
        XCTAssertNil(view.asOfFor(moved.id))
        XCTAssertEqual(view.asOfFor("c_2"), at(1763199000))
    }

    func testSnapshotOlderThanDayShowsHostNotRows() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["h"])
        store.setRemote("h", inventory("h", [row("c_1")], at: 1763113600), receivedAt: at(1763113600))
        let view = store.viewFor("h")
        XCTAssertTrue(view.conversations.isEmpty)
        XCTAssertTrue(view.notSeenRecently)
        XCTAssertTrue(view.hasSnapshot)
    }

    func testPlaintextPairingNeverKeepsRelayRows() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["h"])
        store.setRemote("h", inventory("h", [row("c_1")]), receivedAt: at(1763200000))
        XCTAssertEqual(store.conversationsFor("h").count, 1)
        store.setPrivateHosts(["other"])
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
        XCTAssertFalse(store.isPrivate("h"))
        store.setRemote("h", inventory("h", [row("c_2")]), receivedAt: at(1763200000))
        XCTAssertTrue(store.conversationsFor("h").isEmpty)
    }

    func testLateSnapshotCannotReplaceNewerRelay() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200100) })
        store.setPrivateHosts(["h"])
        store.setRemote("h", inventory("h", [row("c_2")], at: 1763200100), receivedAt: at(1763200100))
        store.setRemote("h", inventory("h", [row("c_1")], at: 1763200000), receivedAt: at(1763200000))
        XCTAssertEqual(store.conversationsFor("h")[0].id, "c_2")
    }

    func testForgettingHostForgetsRelayRowsToo() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["a", "b"])
        store.setRemote("a", inventory("a", [row("c_a")]), receivedAt: at(1763200000))
        store.setRemote("b", inventory("b", [row("c_b")]), receivedAt: at(1763200000))
        store.retainHosts(["a"])
        XCTAssertTrue(store.conversationsFor("b").isEmpty)
        XCTAssertFalse(store.isPrivate("b"))
        store.clearHost("a")
        XCTAssertTrue(store.conversationsFor("a").isEmpty)
        store.clear()
        XCTAssertEqual(store.hostCount, 0)
    }

    func testSessionEndedMakesNoRowRemovesOlderPushedRow() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200200) })
        let sessionB = String(repeating: "b", count: 32)
        store.recordPush("mac-mini", tap(eventId: "d1", status: "completed", category: "task_complete", session: sessionB, atSeconds: 1763200100))
        XCTAssertEqual(store.viewFor("mac-mini").conversations.count, 1)
        store.recordPush("mac-mini", tap(eventId: "s1", status: "completed", category: "session_ended", session: sessionB, atSeconds: 1763200150))
        XCTAssertTrue(store.viewFor("mac-mini").conversations.isEmpty)
        XCTAssertTrue(store.viewFor("mac-mini", keepEnded: true).conversations.isEmpty)
    }

    func testBlindRowNeverOutlivesNewerNews() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200200) })
        let sessionB = String(repeating: "b", count: 32)
        func blind(_ seconds: Int) -> AgentPushInput {
            tap(eventId: "activity", status: "attention", category: "approval_required", atSeconds: seconds)
        }
        store.recordPush("mac-mini", blind(1763200100))
        XCTAssertTrue(store.viewFor("mac-mini").conversations[0].needsYou)
        let doneRow = store.recordPush("mac-mini", tap(eventId: "d9", status: "completed", category: "task_complete", session: sessionB, atSeconds: 1763200150))
        store.markSessionGone("mac-mini", doneRow)
        XCTAssertTrue(store.viewFor("mac-mini").conversations.isEmpty)
        store.recordPush("mac-mini", blind(1763200150))
        XCTAssertEqual(store.viewFor("mac-mini").conversations.count, 1)
    }

    func testBlindTapNeverReplacesNamedRowAndNamedTakesOverBlind() {
        let sessionC = String(repeating: "c", count: 32)
        func namedTap(_ named: Bool) -> AgentPushInput {
            tap(eventId: "same-event", status: "completed", category: "task_complete", session: named ? sessionC : nil, atSeconds: 1763200100)
        }
        var store = AgentInventoryStore(clock: { [self] in at(1763200200) })
        store.recordPush("mac-mini", namedTap(true))
        store.recordPush("mac-mini", namedTap(false))
        var rows = store.viewFor("mac-mini").conversations
        XCTAssertEqual(rows[0].agentSession, sessionC)
        XCTAssertEqual(rows[0].state, .done)
        store = AgentInventoryStore(clock: { [self] in at(1763200200) })
        store.recordPush("mac-mini", namedTap(false))
        store.recordPush("mac-mini", namedTap(true))
        rows = store.viewFor("mac-mini").conversations
        XCTAssertEqual(rows[0].agentSession, sessionC)
    }

    func testResumedSessionShowsAgain() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200400) })
        let sessionB = String(repeating: "b", count: 32)
        store.recordPush("mac-mini", tap(eventId: "d1", status: "completed", category: "task_complete", session: sessionB, atSeconds: 1763200100))
        store.recordPush("mac-mini", tap(eventId: "s1", status: "completed", category: "session_ended", session: sessionB, atSeconds: 1763200150))
        XCTAssertTrue(store.viewFor("mac-mini").conversations.isEmpty)
        store.recordPush("mac-mini", tap(eventId: "w2", status: "completed", category: "task_started", session: sessionB, atSeconds: 1763200300))
        XCTAssertEqual(store.viewFor("mac-mini").conversations[0].state, .working)
        let fresh = AgentInventoryStore(clock: { [self] in at(1763200400) })
        fresh.setPrivateHosts(["mac-mini"])
        fresh.recordPush("mac-mini", tap(eventId: "s1", status: "completed", category: "session_ended", session: sessionB, atSeconds: 1763200150))
        func read(_ seconds: Int) -> AgentConversation {
            AgentConversation(id: "c_r", title: "r", mux: "hc", agent: "claude", state: .working, stateSource: .hook, since: at(seconds), agentSession: sessionB)
        }
        fresh.setRemote("mac-mini", inventory("mac-mini", [read(1763200100)], at: 1763200200), receivedAt: at(1763200200))
        XCTAssertTrue(fresh.viewFor("mac-mini").conversations.isEmpty)
        fresh.setRemote("mac-mini", inventory("mac-mini", [read(1763200300)], at: 1763200350), receivedAt: at(1763200350))
        XCTAssertEqual(fresh.viewFor("mac-mini").conversations.count, 1)
    }

    func testEndedSessionMemoryBounded() {
        let store = AgentInventoryStore(clock: { [self] in at(1763300000) })
        for i in 0..<400 {
            let key = String(i, radix: 16)
            let session = String(repeating: "0", count: 32 - key.count) + key
            store.recordPush("mac-mini", tap(eventId: "e\(i)", status: "completed", category: "session_ended", session: session, atSeconds: 1763200000 + i))
        }
        XCTAssertEqual(store.endedCount("mac-mini"), AgentInventoryStore.endedCap)
        let key = String(1000, radix: 16)
        let session = String(repeating: "0", count: 32 - key.count) + key
        store.recordPush("mac-mini", tap(eventId: "e1000", status: "completed", category: "session_ended", session: session, atSeconds: 1763200000 + 400 + 90000))
        XCTAssertEqual(store.endedCount("mac-mini"), 1)
    }

    func testLateSessionEndedRemovesNothingNewer() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200200) })
        let sessionB = String(repeating: "b", count: 32)
        store.recordPush("mac-mini", tap(eventId: "w1", status: "completed", category: "task_started", session: sessionB, atSeconds: 1763200160))
        store.recordPush("mac-mini", tap(eventId: "s0", status: "completed", category: "session_ended", session: sessionB, atSeconds: 1763200100))
        XCTAssertEqual(store.viewFor("mac-mini").conversations[0].state, .working)
    }

    func testQuestionCarriesTextReadsNeedsYou() {
        let row = agentConversationFromPush(
            tap(project: "Shinphony", question: "Which branch?", agent: "claude"),
            now: at(1763200000)
        )
        XCTAssertEqual(row.id, "p_mac-mini_e_1")
        XCTAssertEqual(row.state, .question)
        XCTAssertEqual(row.stateWord, "Needs you")
        XCTAssertEqual(row.message, "Which branch?")
        XCTAssertEqual(row.agent, "claude")
        XCTAssertEqual(row.directory, "Shinphony")
        XCTAssertNil(row.route)
    }

    func testStatusMapsToRowState() {
        XCTAssertEqual(agentConversationFromPush(tap(status: "attention", project: "x")).state, .approval)
        XCTAssertEqual(agentConversationFromPush(tap(status: "completed", project: "x")).state, .done)
        XCTAssertEqual(agentConversationFromPush(tap(status: "failed", project: "x")).state, .failed)
    }

    func testCategoryNamesStateStatusOnlyWithoutOne() {
        let cases: [(String?, String, AgentState)] = [
            ("task_started", "completed", .working),
            ("task_started", "attention", .working),
            ("task_complete", "completed", .done),
            ("question", "attention", .question),
            ("approval_required", "attention", .approval),
            ("error", "failed", .failed),
            ("session_started", "completed", .idle),
            ("something_new", "attention", .approval),
            (nil, "completed", .done),
        ]
        for (category, status, want) in cases {
            XCTAssertEqual(agentConversationFromPush(tap(status: status, project: "x", category: category)).state, want, "\(category ?? "nil")/\(status)")
        }
    }

    func testResolvedPlanGivesRowTitleRouteSession() {
        let route = AgentRouteContext(title: "fix tap routing", session: "t1jv", thread: "e_1", route: "e_1", multiplexer: "hc")
        let row = agentConversationFromPush(tap(), planRoute: route, now: at(1763200000))
        XCTAssertEqual(row.title, "fix tap routing")
        XCTAssertEqual(row.mux, "hc")
        XCTAssertEqual(row.route?.session, "t1jv")
        XCTAssertEqual(row.session, "t1jv")
    }

    func testPushForPushedHelpersStayFoldedUnderParent() {
        for pushed in ["parent", "child"] {
            let store = AgentInventoryStore(clock: { [self] in at(1763200100) })
            func makeRow(_ id: String, _ window: String, parent: String? = nil) -> AgentConversation {
                AgentConversation(
                    id: id, title: id, mux: "hc", agent: "claude", kind: "agent",
                    state: .done, stateSource: .hook, since: at(1763199000), parent: parent,
                    session: "default", window: window,
                    agentSession: window.padding(toLength: 32, withPad: "0", startingAt: 0).replacingOccurrences(of: "t", with: "a")
                )
            }
            store.setLive("mac-mini", inventory("mac-mini", [
                makeRow("c_parent", "t20f"),
                makeRow("c_i1", "t21g", parent: "c_parent"),
                makeRow("c_i2", "t21h", parent: "c_parent"),
            ]))
            let window = pushed == "parent" ? "t20f" : "t21g"
            let sessionKey = window.padding(toLength: 32, withPad: "0", startingAt: 0).replacingOccurrences(of: "t", with: "a")
            let route = AgentRouteContext(title: "Claude Code — Shinsoku", session: "default", thread: "thread-\(window)", route: "ev-\(window)", binary: String(repeating: "b", count: 64), multiplexer: "hc", window: window)
            store.recordPush(
                "mac-mini",
                tap(eventId: "e_\(pushed)", status: "completed", agent: "claude", context: route, category: "task_complete", session: sessionKey),
                now: at(1763200050)
            )
            let rows = store.viewFor("mac-mini").conversations
            let entries = rows.map { AgentEntry(conversation: $0, hostId: "mac-mini", hostName: "Mac") }
            let sections = buildAgentSections(entries)
            let top = sections.flatMap(\.entries)
            XCTAssertEqual(top.map(\.conversation.id), ["c_parent"])
            XCTAssertEqual(top[0].helpers.count, 2)
            XCTAssertTrue(rows.allSatisfy { !$0.isShell })
        }
    }
}
