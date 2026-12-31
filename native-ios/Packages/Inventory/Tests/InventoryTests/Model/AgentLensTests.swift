import Foundation
import XCTest
@testable import Inventory

final class AgentLensTests: XCTestCase {
    private func at(_ seconds: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(seconds)) }

    private func makeEntry(
        _ id: String, state: AgentState = .idle, source: AgentStateSource = .hook,
        title: String = "row", agent: String? = "claude", kind: String? = nil, mux: String = "hc",
        directory: String? = "/Users/me/repos/Shinphony", message: String? = nil,
        hostId: String = "mac-mini", hostName: String = "Mac mini", parent: String? = nil,
        at seconds: Int = 1763199990
    ) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(
                id: id, title: title, mux: mux, directory: directory, agent: agent, kind: kind,
                state: state, stateSource: source, since: at(seconds), message: message, parent: parent
            ),
            hostId: hostId, hostName: hostName
        )
    }

    private func ids(_ sections: [AgentSectionView]) -> [String] {
        sections.flatMap { $0.entries.map(\.id) }
    }

    func testFiveSectionsInDesignOrderEmptyOmitted() {
        let sections = buildAgentSections([
            makeEntry("quiet", state: .idle),
            makeEntry("working", state: .working),
            makeEntry("done-unread", state: .done),
            makeEntry("failed", state: .failed),
            makeEntry("question", state: .question),
            makeEntry("approval", state: .approval),
        ])
        XCTAssertEqual(sections.map(\.section), [.needsYou, .failed, .done, .working, .quiet])
        XCTAssertEqual(sections.first?.title, "Needs you")
        XCTAssertEqual(sections.last?.title, "Quiet (1)")
    }

    func testInsideSectionNewestFirst() {
        let sections = buildAgentSections([
            makeEntry("old", state: .working, at: 1763199000),
            makeEntry("new", state: .working, at: 1763199990),
            makeEntry("middle", state: .working, at: 1763199500),
        ])
        XCTAssertEqual(ids(sections), ["new", "middle", "old"])
    }

    func testEqualTimestampsFallBackToTitleThenId() {
        let sections = buildAgentSections([
            makeEntry("b", title: "beta"),
            makeEntry("a", title: "beta"),
            makeEntry("c", title: "alpha"),
        ])
        XCTAssertEqual(ids(sections), ["c", "a", "b"])
    }

    func testEveryStateReadUnreadSourceLandsInOnePlace() {
        let table: [(AgentState, Bool, Bool, AgentSection)] = [
            (.question, false, false, .needsYou), (.question, true, false, .needsYou),
            (.approval, false, false, .needsYou), (.failed, false, false, .failed),
            (.failed, true, false, .failed), (.done, false, false, .done),
            (.done, true, false, .quiet), (.working, false, false, .working),
            (.working, true, false, .working), (.idle, false, false, .quiet),
            (.unknown, false, false, .quiet),
            (.question, false, true, .quiet), (.failed, false, true, .quiet),
            (.done, false, true, .quiet), (.working, false, true, .working),
            (.idle, true, true, .quiet),
        ]
        for (state, read, coarse, expected) in table {
            let e = makeEntry("x", state: state, source: coarse ? .mux : .hook, mux: coarse ? "tmux" : "hc")
            XCTAssertEqual(agentSectionOf(e, unread: !read), expected, "\(state) read=\(read) coarse=\(coarse)")
        }
    }

    func testHcCoarseDoneUnreadLandsInDoneSection() {
        let e = makeEntry("x", state: .done, source: .mux, mux: "hc")
        XCTAssertEqual(agentSectionOf(e, unread: true), .done)
        XCTAssertEqual(agentSectionOf(e, unread: false), .quiet)
    }

    func testLastSeenTurnsDoneQuietNewerDoneUnread() {
        let lastSeen = ["seen": at(1763199990)]
        XCTAssertFalse(agentEntryUnread(makeEntry("seen", state: .done), lastSeen: lastSeen))
        XCTAssertTrue(agentEntryUnread(makeEntry("new", state: .done, at: 1763200100), lastSeen: lastSeen))
        XCTAssertTrue(agentEntryUnread(makeEntry("never", state: .done), lastSeen: lastSeen))
    }

    func testPlainPaneAndWorkingNeverUnread() {
        XCTAssertFalse(agentEntryUnread(makeEntry("plain", state: .unknown, source: .none), lastSeen: [:]))
        XCTAssertFalse(agentEntryUnread(makeEntry("busy", state: .working), lastSeen: [:]))
        XCTAssertFalse(agentEntryUnread(makeEntry("sitting", state: .idle), lastSeen: [:]))
        XCTAssertTrue(agentEntryUnread(makeEntry("broken", state: .failed), lastSeen: [:]))
        XCTAssertTrue(agentEntryUnread(makeEntry("ask", state: .question), lastSeen: [:]))
    }

    func testHelperFoldsUnderParentKeepsOwnState() {
        let sections = buildAgentSections([
            makeEntry("parent", state: .working, at: 1763199000),
            makeEntry("helper", state: .question, parent: "parent", at: 1763199990),
        ])
        XCTAssertEqual(sections.count, 1)
        XCTAssertEqual(sections[0].section, .working)
        XCTAssertEqual(sections[0].entries[0].id, "parent")
        XCTAssertEqual(sections[0].entries[0].helpers.map(\.id), ["helper"])
    }

    func testOrphanHelperStaysOwnRow() {
        XCTAssertEqual(ids(buildAgentSections([makeEntry("orphan", state: .idle, parent: "gone")])), ["orphan"])
    }

    private var filterRows: [AgentEntry] {
        [
            makeEntry("a", title: "fix tap routing", agent: "claude", directory: "/Users/me/repos/Shinphony", message: "Which branch?"),
            makeEntry("b", title: "land the release notes", agent: "codex", directory: "/Users/me/repos/Demo-project", hostId: "staging", hostName: "Staging"),
        ]
    }

    func testSearchMatchesTitleAgentFolderMessage() {
        XCTAssertEqual(filterAgentEntries(filterRows, query: "tap").map(\.id), ["a"])
        XCTAssertEqual(filterAgentEntries(filterRows, query: "CODEX").map(\.id), ["b"])
        XCTAssertEqual(filterAgentEntries(filterRows, query: "demo-project").map(\.id), ["b"])
        XCTAssertEqual(filterAgentEntries(filterRows, query: "branch").map(\.id), ["a"])
        XCTAssertTrue(filterAgentEntries(filterRows, query: "nothing").isEmpty)
        XCTAssertEqual(filterAgentEntries(filterRows).map(\.id), ["a", "b"])
    }

    func testHitInsideHelperKeepsParentWithThatHelper() {
        let withHelper = [
            filterRows[0].copyWith(helpers: [
                makeEntry("helper", title: "inventory fixtures", directory: "/Users/me/repos/ShinphonyHook", parent: "a"),
            ]),
            filterRows[1],
        ]
        let filtered = filterAgentEntries(withHelper, query: "inventory")
        XCTAssertEqual(filtered.map(\.id), ["a"])
        XCTAssertEqual(filtered[0].helpers.map(\.id), ["helper"])
    }

    func testHostFilterKeepsOneMachine() {
        XCTAssertEqual(filterAgentEntries(filterRows, hostIds: ["staging"]).map(\.id), ["b"])
    }

    func testRelaySnapshotListsHostNotConnected() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["capture-staging"])
        store.setRemote(
            "capture-staging",
            AgentInventory(hostId: "capture-staging", generatedAt: at(1763199820), conversations: [
                AgentConversation(id: "c_remote", title: "reindex the search tables", mux: "hc", agent: "codex", state: .working, stateSource: .hook, since: at(1763199800)),
            ]),
            receivedAt: at(1763199820)
        )
        func entriesNow() -> [AgentEntry] {
            let view = store.viewFor("capture-staging", now: at(1763200000))
            return view.conversations.map { AgentEntry(conversation: $0, hostId: "capture-staging", hostName: "Staging", asOf: view.asOfFor($0.id)) }
        }
        let entries = entriesNow()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].asOf, at(1763199820))
        store.setLive("capture-staging", AgentInventory(hostId: "capture-staging", generatedAt: at(1763200000), conversations: [
            AgentConversation(id: "c_remote", title: "reindex the search tables", mux: "hc", state: .working, stateSource: .hook),
        ]))
        XCTAssertNil(entriesNow()[0].asOf)
    }

    func testHostWithNothingGetsLineHostWithRowsDoesNot() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["capture-staging", "capture-prod"])
        store.setLive("capture-prod", AgentInventory(hostId: "capture-prod", generatedAt: at(1763200000), conversations: [
            AgentConversation(id: "c_1", title: "fix tap routing", mux: "hc", state: .working, stateSource: .hook),
        ]))
        let hosts = [
            AgentHostInfo(id: "capture-staging", name: "Staging"),
            AgentHostInfo(id: "capture-prod", name: "Production"),
        ]
        let liveEntry = AgentEntry(conversation: AgentConversation(id: "c_1", title: "fix tap routing", mux: "hc", state: .working, stateSource: .hook), hostId: "capture-prod", hostName: "Production")
        var notes = buildAgentHostNotes(entries: [liveEntry], hosts: hosts, store: store, now: at(1763200000))
        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes[0].hostId, "capture-staging")
        XCTAssertEqual(notes[0].state, .waiting)
        XCTAssertEqual(notes[0].text, "Waiting for the first report")
        XCTAssertFalse(notes[0].hookOutdated)
        notes = buildAgentHostNotes(entries: [liveEntry], hosts: hosts, store: store, now: at(1763200000), outdatedHooks: ["capture-staging"])
        XCTAssertTrue(notes[0].hookOutdated)
        XCTAssertEqual(notes[0].text, "Update Shinphony Hook on this computer to see its agents here")
        store.setPrivateHosts(["capture-prod"])
        XCTAssertTrue(buildAgentHostNotes(entries: [liveEntry], hosts: hosts, store: store, now: at(1763200000)).isEmpty)
        _ = notes
    }

    func testSnapshotFromDayAgoIsHostLineNotRows() {
        let store = AgentInventoryStore(clock: { [self] in at(1763200000) })
        store.setPrivateHosts(["capture-lab"])
        store.setRemote(
            "capture-lab",
            AgentInventory(hostId: "capture-lab", generatedAt: at(1763113600), conversations: [
                AgentConversation(id: "c_old", title: "ghostty parity", mux: "hc", state: .idle, stateSource: .hook),
            ]),
            receivedAt: at(1763113600)
        )
        let view = store.viewFor("capture-lab", now: at(1763200000))
        XCTAssertTrue(view.conversations.isEmpty)
        let notes = buildAgentHostNotes(entries: [], hosts: [AgentHostInfo(id: "capture-lab", name: "Home Lab")], store: store, now: at(1763200000))
        XCTAssertEqual(notes[0].state, .notSeenRecently)
        XCTAssertEqual(notes[0].text, "Not seen recently")
        XCTAssertEqual(notes[0].lastSeen, at(1763113600))
    }

    func testShellsLeaveSectionsQuietGroupsMachineProject() {
        let now = at(1763200000)
        let entries = [
            makeEntry("quiet-today", state: .idle, at: 1763180000),
            makeEntry("quiet-old", state: .idle, directory: "/Users/me/repos/Demo-project", at: 1763000000),
            makeEntry("quiet-other-host", state: .idle, directory: "/srv/demo-project", hostId: "staging", hostName: "Staging", at: 1763190000),
            makeEntry("shell", state: .working, source: .mux, agent: nil, kind: "shell", mux: "tmux", directory: "/srv/app", at: 1763199000),
        ]
        let view = buildAgentLensView(entries, now: now)
        XCTAssertTrue(view.sections.allSatisfy { $0.section != .working })
        XCTAssertNotNil(view.quiet)
        XCTAssertEqual(view.quiet!.count, 2)
        XCTAssertEqual(view.quiet!.groups.count, 2)
        let hostA = view.quiet!.groups.first { $0.hostId == "mac-mini" }!
        XCTAssertEqual(hostA.project, "Shinphony")
        XCTAssertEqual(hostA.label, "Mac mini · Shinphony")
        XCTAssertEqual(hostA.entries.map(\.id), ["quiet-today"])
        XCTAssertEqual(view.quiet!.olderGroups[0].entries.map(\.id), ["quiet-old"])
        XCTAssertEqual(view.quiet!.olderCount, 1)
        XCTAssertEqual(view.shellGroups[0].hostId, "mac-mini")
        XCTAssertEqual(view.shellGroups[0].entries.map(\.id), ["shell"])
        XCTAssertEqual(view.shellGroups[0].label, "Mac mini · app")
        XCTAssertEqual(view.shellCount, 1)
    }

    func testUpdatingLineIsProgressNote() {
        let store = AgentInventoryStore()
        let notes = buildAgentHostNotes(entries: [], hosts: [AgentHostInfo(id: "capture-prod", name: "Production")], store: store, updatingHooks: ["capture-prod"])
        XCTAssertEqual(notes[0].state, .updating)
        XCTAssertEqual(notes[0].text, "Updating Hook…")
        XCTAssertTrue(notes[0].isProgress)
    }

    func testConnectedHcBlockedRowAsksForUser() {
        let blocked = makeEntry("blocked", state: .question, source: .mux, mux: "hc")
        XCTAssertTrue(blocked.conversation.asksForUser)
        XCTAssertEqual(agentSectionOf(blocked, unread: true), .needsYou)
        let tmux = makeEntry("tmux", state: .question, source: .mux, mux: "tmux")
        XCTAssertFalse(tmux.conversation.asksForUser)
        XCTAssertEqual(agentSectionOf(tmux, unread: true), .quiet)
    }

    func testPlainTerminalWaitsFoldedUnderComputer() {
        let view = buildAgentLensView([
            makeEntry("c_working", state: .working, title: "reindex"),
            makeEntry("c_shell", state: .working, source: .mux, title: "api", agent: nil, mux: "tmux", directory: "/srv/app"),
        ], now: at(1763200000))
        XCTAssertEqual(view.shellGroups.count, 1)
        XCTAssertEqual(view.shellGroups[0].hostId, "mac-mini")
        XCTAssertEqual(view.shellGroups[0].entries.map(\.id), ["c_shell"])
    }

    func testEachComputerFoldsItsOwnTerminals() {
        let view = buildAgentLensView([
            makeEntry("c_shell_a", state: .working, source: .mux, title: "api", agent: nil, mux: "tmux", directory: "/srv/app"),
            makeEntry("c_shell_b", state: .working, source: .mux, title: "logs", agent: nil, mux: "tmux", directory: "/srv/app/logs", hostId: "capture-lab", hostName: "Home Lab"),
        ], now: at(1763200000))
        XCTAssertEqual(Set(view.shellGroups.map(\.hostId)), ["mac-mini", "capture-lab"])
        XCTAssertEqual(view.shellGroups.first { $0.hostId == "mac-mini" }?.entries.map(\.id), ["c_shell_a"])
        XCTAssertEqual(view.shellGroups.first { $0.hostId == "capture-lab" }?.entries.map(\.id), ["c_shell_b"])
    }

    func testRowIdleOverDayWaitsUnderOlder() {
        let view = buildAgentLensView([
            makeEntry("c_today", state: .idle, title: "today work", at: 1763199990),
            makeEntry("c_old", state: .idle, title: "last week work", at: 1763200000 - 30 * 3600),
        ], now: at(1763200000))
        XCTAssertEqual(view.quiet?.groups.flatMap { $0.entries.map(\.id) }, ["c_today"])
        XCTAssertEqual(view.quiet?.olderGroups.flatMap { $0.entries.map(\.id) }, ["c_old"])
    }

    func testGroupOrdersRowsWayListOrdersThem() {
        let sections = buildAgentSections([
            makeEntry("c_idle", state: .idle, title: "idle work"),
            makeEntry("c_ask", state: .question, title: "needs an answer"),
            makeEntry("c_working", state: .working, title: "busy work"),
        ])
        XCTAssertEqual(sections.map(\.section), [.needsYou, .working, .quiet])
    }

    func testSearchKeepsOnlyMatchingRows() {
        let view = filterAgentEntries([
            makeEntry("c_today", title: "ghostty parity"),
            makeEntry("c_other", title: "something else"),
        ], query: "ghostty")
        XCTAssertEqual(view.map(\.id), ["c_today"])
    }

    func testGroupHeaderCountsRowsItHolds() {
        let view = buildAgentLensView([
            makeEntry("c_one", state: .idle, title: "first"),
            makeEntry("c_two", state: .idle, title: "second"),
        ], now: at(1763200000))
        XCTAssertEqual(view.quiet?.groups[0].count, 2)
        XCTAssertEqual(view.quiet?.groups[0].label, "Mac mini · Shinphony")
    }

    func testSortIsTotalOrderStableAndIdempotent() {
        var state: UInt64 = 0x12345678
        func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        for _ in 0..<1000 {
            let count = Int(next() % 12)
            var list: [AgentEntry] = []
            for i in 0..<count {
                let since = Int(next() % 4)
                let title = ["alpha", "Beta", "gamma"][Int(next() % 3)]
                let id = ["a", "b", "c"][Int(next() % 3)]
                let e = AgentEntry(
                    conversation: AgentConversation(
                        id: id, title: title, state: .working, stateSource: .hook,
                        since: since == 0 ? nil : at(1763200000 + since * 60)
                    ),
                    hostId: "h", hostName: "host\(i)"
                )
                list.append(e)
            }
            let sorted = sortedAgentEntries(list)
            XCTAssertEqual(sortedAgentEntries(sorted).map(\.hostName), sorted.map(\.hostName))
            for i in 1..<max(sorted.count, 1) {
                XCTAssertFalse(agentEntryComesFirst(sorted[i], sorted[i - 1]))
            }
            for i in 0..<sorted.count {
                for j in (i + 1)..<sorted.count where sorted[i].conversation.id == sorted[j].conversation.id
                    && sorted[i].title.lowercased() == sorted[j].title.lowercased()
                    && sorted[i].conversation.since == sorted[j].conversation.since {
                    let before = Int(sorted[i].hostName.dropFirst(4))!
                    let after = Int(sorted[j].hostName.dropFirst(4))!
                    XCTAssertLessThan(before, after)
                }
            }
        }
    }
}
