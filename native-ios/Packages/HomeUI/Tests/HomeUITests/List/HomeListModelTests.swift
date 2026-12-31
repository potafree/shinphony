import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

final class HomeTestSupport {
    static let now = Date(timeIntervalSince1970: 1_763_200_000)

    static func entry(
        _ id: String,
        title: String = "fix tap routing",
        agent: String? = "claude",
        mux: String = "hc",
        state: AgentState = .working,
        source: AgentStateSource = .hook,
        message: String? = nil,
        directory: String? = "/Users/me/repos/Shinphony",
        since: Date? = nil,
        hostId: String = "capture-prod",
        hostName: String = "Production",
        parent: String? = nil,
        titleIsHost: Bool = false,
        asOf: Date? = nil,
        groupName: String? = "shinphony"
    ) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(
                id: id, title: title, titleIsHost: titleIsHost, mux: mux,
                group: groupName.map { AgentGroup(name: $0) },
                directory: directory, agent: agent, state: state, stateSource: source,
                since: since ?? now.addingTimeInterval(-120), message: message, parent: parent
            ),
            hostId: hostId, hostName: hostName, asOf: asOf
        )
    }

    static func server(_ id: String, _ name: String) -> ServerProfile {
        ServerProfile(id: id, name: name, host: "\(id).local", port: 22, username: "me")
    }

    static func treeMachine(
        _ id: String,
        _ name: String,
        groups: [TreeGroup],
        connected: Bool = true,
        stateLabel: String? = nil
    ) -> TreeMachine {
        TreeMachine(server: server(id, name), connected: connected, stateLabel: stateLabel ?? "Connected", groups: groups)
    }

    static func treeConversation(
        _ id: String,
        title: String,
        activity: String? = "working",
        message: String? = nil,
        agent: String? = "claude",
        helpers: [TreeConversation] = [],
        isOpen: Bool = false,
        updatedAt: Date? = nil
    ) -> TreeConversation {
        TreeConversation(id: id, title: title, agent: agent, activity: activity, message: message,
                         updatedAt: updatedAt ?? now.addingTimeInterval(-60), isOpen: isOpen, helpers: helpers)
    }

    static func input(
        entries: [AgentEntry] = [],
        tree: ConversationTree? = nil,
        recent: [RecentCandidate] = [],
        currentId: String? = nil,
        hostNotes: [AgentHostNote] = [],
        computers: [HomeComputerInput] = [],
        now: Date = now,
        compact: Bool = false,
        needsYouExpanded: Bool = false,
        expandedMachines: Set<String> = [],
        collapsedGroups: Set<String> = [],
        expandedHelpers: Set<String> = [],
        layout: HomeLayout = .list
    ) -> HomeListInput {
        var input = HomeListInput(
            entries: entries, tree: tree, recentCandidates: recent, currentId: currentId,
            hostNotes: hostNotes, computers: computers, now: now, compact: compact,
            needsYouExpanded: needsYouExpanded, expandedMachines: expandedMachines,
            collapsedGroups: collapsedGroups, expandedHelpers: expandedHelpers
        )
        // The rows tests below predate D4's cards; they cover the List layout.
        input.layout = layout
        return input
    }
}

final class AgentRowDataTests: XCTestCase {

    func testPrimarySpokenBeforeHarnessWithoutChangingRouteLessRows() {
        let row = homeAgentRowData(entry: HomeTestSupport.entry("test", title: "Project", agent: "codex"), unread: false, now: HomeTestSupport.now)
        XCTAssertTrue(row.spokenLabel.hasPrefix("Project, Codex"))
        XCTAssertEqual(row.id, "test")
        testRouteLessRowIsTitledWithItsAgentAndHasNoActionLine()
    }


    func testKnownAgentIsMonogramTileWithFullName() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", agent: "claude"), unread: false, now: HomeTestSupport.now)
        XCTAssertEqual(data.monogram, "Cl")
        XCTAssertTrue(data.spokenLabel.hasPrefix("fix tap routing, Claude Code"))
    }

    func testMultiplexerIsNeverTheMark() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", agent: nil, mux: "tmux", source: .mux), unread: false, now: HomeTestSupport.now)
        XCTAssertNil(data.markName)
        XCTAssertNil(data.monogram)
        XCTAssertTrue(data.spokenLabel.hasPrefix("fix tap routing"))
    }

    func testEveryKnownAgentHasItsOwnMark() {
        let known: [(String, String, String)] = [
            ("claude", "Claude Code", "Cl"), ("codex", "Codex", "Cx"), ("agy", "Antigravity", "Ag"),
            ("dsh", "dsh", "ds"), ("pi", "pi", "π"), ("omp", "omp", "om")
        ]
        for (agent, name, monogram) in known {
            let data = homeAgentRowData(entry: HomeTestSupport.entry("c_\(agent)", agent: agent), unread: false, now: HomeTestSupport.now)
            XCTAssertEqual(data.markName, name, agent)
            XCTAssertEqual(data.monogram, monogram, agent)
        }
        let mystery = homeAgentRowData(entry: HomeTestSupport.entry("c_m", agent: "mystery-agent"), unread: false, now: HomeTestSupport.now)
        XCTAssertNil(mystery.markName)
    }

    func testUnreadIsAccentDotInLeadingGutter() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", title: "land the release notes"), unread: true, now: HomeTestSupport.now)
        XCTAssertTrue(data.showsUnreadDot)
    }

    func testUnreadTitleIsSemiboldReadTitleRegular() {
        let read = homeAgentRowData(entry: HomeTestSupport.entry("c_row"), unread: false, now: HomeTestSupport.now)
        let unread = homeAgentRowData(entry: HomeTestSupport.entry("c_unread"), unread: true, now: HomeTestSupport.now)
        XCTAssertFalse(read.titleSemibold)
        XCTAssertTrue(unread.titleSemibold)
    }

    func testReadRowHasNoGutterDotAtAll() {
        XCTAssertFalse(homeAgentRowData(entry: HomeTestSupport.entry("c_row"), unread: false, now: HomeTestSupport.now).showsUnreadDot)
    }

    func testNeedsYouRowShowsQuestionOnThirdLine() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", state: .question, message: "Which branch should I push to?"), unread: false, now: HomeTestSupport.now)
        XCTAssertEqual(data.messageLine, "Which branch should I push to?")
        XCTAssertEqual(data.stateWord, "Question", "NR-99c round 2: the Needs you header says Needs you; the row says its kind")
    }

    func testWorkingRowDoesNotRepeatLastMessage() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", agent: "codex", message: "Running the migration"), unread: false, now: HomeTestSupport.now)
        XCTAssertNil(data.messageLine)
    }

    func testNarrowSidebarKeepsTwoLines() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", state: .question, message: "Which branch should I push to?"), unread: false, now: HomeTestSupport.now, compact: true)
        XCTAssertNil(data.messageLine)
    }

    private func untargeted(_ state: AgentState) -> AgentEntry {
        var entry = HomeTestSupport.entry("p_h_u1", title: "Shinphony", agent: nil, mux: "shell", state: state, titleIsHost: true, groupName: nil)
        entry.hostName = "Mac mini"
        entry.hostId = "h"
        return entry
    }

    // NR-99c r2: a route-less row is titled with its agent (never the computer); with no question it has no note.
    func testRouteLessRowIsTitledWithItsAgentAndHasNoActionLine() {
        let data = homeAgentRowData(entry: untargeted(.approval), unread: true, now: HomeTestSupport.now)
        XCTAssertEqual(data.title, "Agent")
        XCTAssertNil(data.messageLine)
        XCTAssertFalse(data.spokenLabel.contains("Open the session list"))
        XCTAssertTrue(data.spokenLabel.contains("Mac mini"))
    }

    func testRouteLessDoneRowHasNoActionLineEither() {
        let data = homeAgentRowData(entry: untargeted(.done), unread: false, now: HomeTestSupport.now)
        XCTAssertNil(data.messageLine)
    }

    func testRowWithNoStateShowsNoTime() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", title: "Shell", agent: nil, state: .unknown, source: .none), unread: false, now: HomeTestSupport.now)
        XCTAssertEqual(data.timeText, "")
    }

    func testStatefulRowKeepsRelativeTime() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row"), unread: false, now: HomeTestSupport.now)
        XCTAssertEqual(data.timeText, "2m")
    }

    func testRelaySnapshotOverMinuteOldSaysHowOld() {
        let entry = HomeTestSupport.entry("c_row", asOf: HomeTestSupport.now.addingTimeInterval(-180))
        let data = homeAgentRowData(entry: entry, unread: false, now: HomeTestSupport.now)
        XCTAssertEqual(data.asOfText, "as of 3m")
    }

    func testFreshSnapshotAndLiveRowSayNothing() {
        let fresh = homeAgentRowData(entry: HomeTestSupport.entry("c_row", asOf: HomeTestSupport.now.addingTimeInterval(-20)), unread: false, now: HomeTestSupport.now)
        XCTAssertNil(fresh.asOfText)
        let live = homeAgentRowData(entry: HomeTestSupport.entry("c_row"), unread: false, now: HomeTestSupport.now)
        XCTAssertNil(live.asOfText)
    }

    func testHostWithRowsKeepsAgeOffRowsWhenAsked() {
        let entry = HomeTestSupport.entry("c_row", asOf: HomeTestSupport.now.addingTimeInterval(-180))
        XCTAssertNil(homeAgentRowData(entry: entry, unread: false, now: HomeTestSupport.now, showAsOf: false).asOfText)
    }

    func testSpokenRowCarriesAgeToo() {
        let entry = HomeTestSupport.entry("c_row", asOf: HomeTestSupport.now.addingTimeInterval(-7200))
        let data = homeAgentRowData(entry: entry, unread: false, now: HomeTestSupport.now)
        XCTAssertTrue(data.spokenLabel.contains("Production, as of 2h") || data.spokenLabel.contains("as of 2h"))
    }

    func testWaitingHostSaysOnlyThatItIsWaiting() {
        let note = AgentHostNote(hostId: "capture-staging", hostName: "Staging", state: .waiting)
        let data = homeHostNoteRowData(note: note, now: HomeTestSupport.now, canOpen: false)
        XCTAssertEqual(data.line, "Waiting for the first report")
        XCTAssertFalse(data.canOpen)
        XCTAssertEqual(homeHostNoteLine(note, now: HomeTestSupport.now), "Waiting for the first report")
    }

    func testHookWeKnowIsOldNamesTheUpdate() {
        let note = AgentHostNote(hostId: "capture-staging", hostName: "Staging", state: .waiting, hookOutdated: true)
        XCTAssertEqual(homeHostNoteLine(note, now: HomeTestSupport.now), "Update Shinphony Hook on this computer to see its agents here")
    }

    func testHostPastADaySaysWhenLastSeenAndOpens() {
        let note = AgentHostNote(hostId: "capture-lab", hostName: "Home Lab", state: .notSeenRecently, lastSeen: HomeTestSupport.now.addingTimeInterval(-2 * 24 * 3600))
        let data = homeHostNoteRowData(note: note, now: HomeTestSupport.now, canOpen: true)
        XCTAssertEqual(data.line, "Not seen recently · Last seen 2d ago")
        XCTAssertTrue(data.spokenLabel.hasPrefix("Home Lab, not seen recently"))
        XCTAssertTrue(data.canOpen)
    }

    func testSnapshotWithNoArrivalTimeSaysSo() {
        let note = AgentHostNote(hostId: "capture-lab", hostName: "Home Lab", state: .notSeenRecently)
        XCTAssertEqual(homeHostNoteLine(note, now: HomeTestSupport.now), "Not seen recently · No report yet")
    }

    func testNoteLineNeverInventsAgeForWaitingHost() {
        let note = AgentHostNote(hostId: "h", hostName: "Home Lab", state: .waiting)
        XCTAssertEqual(homeHostNoteLine(note, now: HomeTestSupport.now), "Waiting for the first report")
    }

    func testTapAndSpokenLabelCarrySameFacts() {
        let data = homeAgentRowData(entry: HomeTestSupport.entry("c_row", state: .question, message: "Which branch?"), unread: true, now: HomeTestSupport.now)
        XCTAssertTrue(data.spokenLabel.lowercased().contains("question"))
        XCTAssertTrue(data.spokenLabel.contains("fix tap routing"))
        XCTAssertTrue(data.spokenLabel.contains("unread"))
    }
}

final class ListInvariantHomeTests: XCTestCase {
    private func seededEntries(_ seed: Int) -> [AgentEntry] {
        var state = UInt64(seed &+ 1) &* 2_654_435_761 &+ 97
        func next(_ bound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(bound))
        }
        let states: [AgentState] = [.question, .working, .done, .failed, .idle, .unknown]
        let count = 3 + next(8)
        return (0..<count).map { index in
            let dto = next(180)
            return HomeTestSupport.entry(
                "c_\(seed)_\(index)", title: "task \(next(20))",
                state: states[next(states.count)],
                since: HomeTestSupport.now.addingTimeInterval(Double(-dto)),
                asOf: next(3) == 0 ? HomeTestSupport.now.addingTimeInterval(Double(-next(600))) : nil
            )
        }
    }

    func testG1G3SeededListSequencesFollowRules() {
        var sawOld = 0, sawRecent = 0
        for seed in 0..<400 {
            let entries = seededEntries(seed)
            for entry in entries {
                let label = homeAsOfLabel(entry.asOf, now: HomeTestSupport.now)
                if let asOf = entry.asOf {
                    if HomeTestSupport.now.timeIntervalSince(asOf) >= 60 { XCTAssertEqual(label, "as of \(homeRelativeTime(asOf, now: HomeTestSupport.now))"); sawOld += 1 }
                    else { XCTAssertNil(label); sawRecent += 1 }
                } else { XCTAssertNil(label) }
            }
            let shuffled = Array(entries.reversed())
            let a = HomeListSnapshot.build(HomeTestSupport.input(entries: entries))
            let b = HomeListSnapshot.build(HomeTestSupport.input(entries: shuffled))
            XCTAssertEqual(a.itemIds, b.itemIds, "seed \(seed): order depends on arrival order")
            let filtered = filterHomeListInput(HomeTestSupport.input(entries: entries), query: "task 1")
            func agentIds(_ snap: HomeListSnapshot) -> [String] {
                var seen: [String] = []
                for item in (snap.sections.first { $0.id == "computers" }?.items ?? []) {
                    if let id = item.agent?.id ?? item.tree?.id, !seen.contains(id) { seen.append(id) }
                }
                return seen
            }
            let keptIds = agentIds(HomeListSnapshot.build(filtered))
            let originalIds = agentIds(a)
            XCTAssertEqual(keptIds, originalIds.filter { keptIds.contains($0) }, "seed \(seed): search reordered")
        }
        XCTAssertGreaterThan(sawOld, 100)
        XCTAssertGreaterThan(sawRecent, 0)
    }

    func testListSequenceIsPureFunctionOfSeed() {
        XCTAssertEqual(seededEntries(11).map(\.id), seededEntries(11).map(\.id))
        XCTAssertEqual(
            HomeListSnapshot.build(HomeTestSupport.input(entries: seededEntries(11))).itemIds,
            HomeListSnapshot.build(HomeTestSupport.input(entries: seededEntries(11))).itemIds
        )
    }
}

final class HomeListSnapshotTests: XCTestCase {
    func testOneHomeNeedsYouContinueWorkingThenTree() {
        let entries = [
            HomeTestSupport.entry("n1", state: .question, message: "Allow?"),
            HomeTestSupport.entry("w1", state: .working)
        ]
        let recent = [RecentCandidate(id: "w1", serverId: "s1", focusedAt: HomeTestSupport.now.addingTimeInterval(-10)),
                      RecentCandidate(id: "other", serverId: "s1", focusedAt: HomeTestSupport.now.addingTimeInterval(-20))]
        let snap = HomeListSnapshot.build(HomeTestSupport.input(entries: entries, recent: recent))
        XCTAssertEqual(snap.sections.map(\.id), ["needs-you", "recent", "computers"])
        XCTAssertEqual(snap.sections.map(\.title), ["Needs You", "Continue Working", "Computers"])
    }

    func testThreeNeedsYouRowsThenMoreExpandsRest() {
        let entries = (0..<5).map { HomeTestSupport.entry("n\($0)", state: .question, since: HomeTestSupport.now.addingTimeInterval(Double(-$0 * 60))) }
        let snap = HomeListSnapshot.build(HomeTestSupport.input(entries: entries))
        let needs = snap.sections.first { $0.id == "needs-you" }?.items ?? []
        XCTAssertEqual(needs.filter { $0.kind == .needsYouRow }.count, 3)
        XCTAssertEqual(needs.last?.kind, .needsYouMore)
        XCTAssertEqual(needs.last?.count, 2)
        XCTAssertEqual(needs.last?.title, "2 more")
        let expanded = HomeListSnapshot.build(HomeTestSupport.input(entries: entries, needsYouExpanded: true))
        let expNeeds = expanded.sections.first { $0.id == "needs-you" }?.items ?? []
        XCTAssertEqual(expNeeds.filter { $0.kind == .needsYouRow }.count, 5)
        XCTAssertFalse(expNeeds.contains { $0.kind == .needsYouMore })
    }

    func testSidebarTreeExpandsWithoutConnecting() {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t1", title: "Fix login")])
        ])
        let other = HomeTestSupport.treeMachine("s2", "devbox", groups: [])
        let tree = ConversationTree(machines: [machine, other])
        var foldedInput = HomeTestSupport.input(tree: tree)
        foldedInput.presentation = .sidebar
        let folded = HomeListSnapshot.build(foldedInput)
        XCTAssertFalse(folded.itemIds.contains { $0.contains("t1") })
        var expandedInput = HomeTestSupport.input(tree: tree, expandedMachines: ["s1"])
        expandedInput.presentation = .sidebar
        let expanded = HomeListSnapshot.build(expandedInput)
        XCTAssertTrue(expanded.itemIds.contains { $0.contains("t1") })
    }

    /// #716: while the saved computers load, Home is neutral: no first-run row.
    func testLoadingHomeShowsNothingNotTheFirstRunState() {
        XCTAssertTrue(HomeListSnapshot.build(.loading).sections.isEmpty)
        var dashboard = HomeListInput.loading
        dashboard.presentation = .dashboard
        XCTAssertTrue(HomeListSnapshot.build(dashboard).sections.isEmpty)
    }

    func testEmptyHomeOffersAddingFirstComputer() {
        let snap = HomeListSnapshot.build(HomeTestSupport.input())
        XCTAssertEqual(snap.sections.map(\.id), ["empty"])
        XCTAssertEqual(snap.sections.first?.items.first?.kind, .emptyHome)
    }

    func testComputerWithNothingStillShowsItsRow() {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        // D4: the header's + starts a session; there is no full-width New session row.
        XCTAssertEqual(snap.allItems.map(\.kind), [.computerHeader])
        XCTAssertEqual(snap.allItems.first?.computer?.newSessionSelection, "new-session:s1")
    }

    func testWideInboxLabelsStaleHostOnceNotEveryRow() {
        let entry = HomeTestSupport.entry("c1", asOf: HomeTestSupport.now.addingTimeInterval(-600))
        let note = AgentHostNote(hostId: "capture-prod", hostName: "Production", state: .waiting)
        let snap = HomeListSnapshot.build(HomeTestSupport.input(entries: [entry], hostNotes: [note]))
        XCTAssertEqual(snap.allItems.filter { $0.kind == .hostNote }.count, 1)
    }

    func testComputerRowSaysHowOldItsSnapshotIs() {
        let snap = HomeListSnapshot.build(HomeTestSupport.input(computers: [
            HomeComputerInput(id: "s1", name: "Mac mini", stateLabel: "Connected", asOfText: "as of 3m"),
            HomeComputerInput(id: "s2", name: "devbox", stateLabel: "Not connected")
        ]))
        let headers = snap.allItems.filter { $0.kind == .computerHeader }
        XCTAssertTrue(headers.first?.subtitle.contains("as of 3m") == true)
        XCTAssertEqual(headers.count, 2)
    }

    func testHostWithNoSnapshotGetsLineNotEmptyList() {
        let note = AgentHostNote(hostId: "h1", hostName: "Staging", state: .waiting)
        let snap = HomeListSnapshot.build(HomeTestSupport.input(hostNotes: [note], computers: [HomeComputerInput(id: "h1", name: "Staging")]))
        XCTAssertNotEqual(snap.sections.first?.id, "empty")
        XCTAssertTrue(snap.allItems.contains { $0.kind == .hostNote })
    }

    func testSnapshotOverDayOldSaysSoAndDropsRows() {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t1", title: "Old")])
        ], connected: false, stateLabel: "Not seen recently")
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        XCTAssertFalse(snap.allItems.contains { $0.tree?.id == "t1" })
        XCTAssertTrue(snap.allItems.first { $0.kind == .computerHeader }?.subtitle.contains("Not seen recently") == true)
    }

    func testSaysStateAndActionsAndFoldsTree() {
        let helper = HomeTestSupport.treeConversation("h1", title: "helper", activity: "working")
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix", activity: "blocked", helpers: [helper])
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        let row = snap.allItems.compactMap(\.tree).first { $0.id == "t1" }
        XCTAssertEqual(row?.activityLabel, "Needs you")
        XCTAssertTrue(snap.allItems.contains { $0.kind == .helperSummary })
    }

    func testAllQuietRowsAreNotCalledAbsent() {
        let entries = [HomeTestSupport.entry("q1", agent: nil, state: .idle)]
        let snap = HomeListSnapshot.build(HomeTestSupport.input(entries: entries))
        XCTAssertTrue(snap.itemIds.contains { $0.contains("q1") })
        XCTAssertFalse(snap.allItems.contains { $0.title.lowercased().contains("absent") })
    }

    func testIPadSidebarIsComputersTreeWithoutSecondHierarchy() {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t1", title: "Fix")])])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        XCTAssertEqual(snap.allItems.filter { $0.kind == .computerHeader }.map(\.title), ["Mac mini"])
        XCTAssertFalse(snap.sections.contains { $0.id == "needs-you" })
        XCTAssertTrue(snap.allItems.contains { $0.kind == .groupHeader && $0.title == "shinphony" })
    }

    func testANewComputerShowsItsHeaderBeforeAnyRead() {
        let machine = ConversationTree.machine(MachineTreeInput(server: HomeTestSupport.server("s1", "M3 Host"), connected: false))
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        let header = snap.allItems.first { $0.kind == .computerHeader }
        XCTAssertEqual(header?.id, "computer:s1")
        XCTAssertEqual(header?.title, "M3 Host")
        XCTAssertEqual(header?.subtitle, "Not connected")
        XCTAssertEqual(header?.asksToConnect, false)
        XCTAssertTrue(snap.allItems.contains { $0.kind == .reconnect && $0.id == "reconnect:s1" })
    }

    func testAComputerThatNeedsTheUserSaysTapToConnect() {
        let machine = ConversationTree.machine(MachineTreeInput(server: HomeTestSupport.server("s1", "M3 Host"), connected: false))
        let tree = ConversationTree(machines: [machine]).markingNeedsUser(["s1"])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: tree, expandedMachines: ["s1"]))
        let header = snap.allItems.first { $0.kind == .computerHeader }
        XCTAssertEqual(header?.subtitle, "Not connected · Tap to connect")
        XCTAssertEqual(header?.asksToConnect, true)
    }

    func testSearchFiltersTreeAndHelpersStillMatch() {
        let helper = HomeTestSupport.treeConversation("h1", title: "needle helper")
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix", helpers: [helper])
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        let input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"])
        let snap = HomeListSnapshot.build(filterHomeListInput(input, query: "needle"))
        XCTAssertTrue(snap.itemIds.contains { $0.contains("h1") })
        XCTAssertTrue(snap.expandedHelperIds.contains("t1"))
    }

    func testPinnedSessionAlsoListedUnderOwnSpace() {
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix", activity: "idle")
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [conv]),
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [])
        ])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        XCTAssertEqual(snap.allItems.filter { $0.tree?.id == "t1" }.count, 1)
        XCTAssertEqual(Set(snap.itemIds).count, snap.itemIds.count)
    }

    func testCollapsedGroupStaysCollapsedAcrossRebuild() {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t1", title: "Fix")])])
        let input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"], collapsedGroups: ["g1"])
        let a = HomeListSnapshot.build(input)
        let b = HomeListSnapshot.build(input)
        XCTAssertEqual(a.itemIds, b.itemIds)
        let computerItems = a.sections.filter { $0.id.hasPrefix("computers") }.flatMap(\.items)
        XCTAssertFalse(computerItems.contains { $0.tree?.id == "t1" })
    }

    func testHelpersExpandOnTapAndCollapseAgain() {
        let helper = HomeTestSupport.treeConversation("h1", title: "helper")
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix", helpers: [helper])
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        let tree = ConversationTree(machines: [machine])
        let folded = HomeListSnapshot.build(HomeTestSupport.input(tree: tree, expandedMachines: ["s1"]))
        XCTAssertTrue(folded.allItems.contains { $0.kind == .helperSummary })
        let expanded = HomeListSnapshot.build(HomeTestSupport.input(tree: tree, expandedMachines: ["s1"], expandedHelpers: ["t1"]))
        XCTAssertTrue(expanded.allItems.contains { $0.tree?.id == "h1" })
    }

    func testHelperSearchMatchExpandsParentAndClearingRestores() {
        let helper = HomeTestSupport.treeConversation("h1", title: "needle helper")
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix", helpers: [helper])
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        let input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"])
        let hit = filterHomeListInput(input, query: "needle")
        XCTAssertTrue(hit.expandedHelpers.contains("t1"))
        XCTAssertEqual(filterHomeListInput(hit, query: "").expandedHelpers, hit.expandedHelpers)
        XCTAssertEqual(HomeListSnapshot.build(filterHomeListInput(input, query: "")).itemIds, HomeListSnapshot.build(input).itemIds)
    }

    func testRefreshWithUnchangedInventoryKeepsEveryRow() {
        let entries = (0..<6).map { HomeTestSupport.entry("c\($0)") }
        let input = HomeTestSupport.input(entries: entries)
        XCTAssertEqual(HomeListSnapshot.build(input).itemIds, HomeListSnapshot.build(input).itemIds)
        XCTAssertEqual(HomeListSnapshot.build(input).allItems.filter { $0.agent != nil }.count, 6)
    }

    func testOrderEqualsLensNeedsYouOrder() {
        let entries = (0..<4).map { HomeTestSupport.entry("n\($0)", state: .question, since: HomeTestSupport.now.addingTimeInterval(Double(-$0 * 10))) }
        let lensOrder = buildAgentSections(entries).first { $0.section == .needsYou }?.entries.map(\.id)
        let snap = HomeListSnapshot.build(HomeTestSupport.input(entries: entries, needsYouExpanded: true))
        let homeOrder = snap.sections.first { $0.id == "needs-you" }?.items.compactMap { $0.agent?.id }
        XCTAssertEqual(homeOrder, lensOrder)
    }

    func testRecentExcludesNeedsYouCapsFourAndHidesBelowTwo() {
        let entries = [HomeTestSupport.entry("ny", state: .question), HomeTestSupport.entry("a"), HomeTestSupport.entry("b"), HomeTestSupport.entry("c"), HomeTestSupport.entry("d"), HomeTestSupport.entry("e")]
        let recent = entries.enumerated().map { RecentCandidate(id: $0.element.id, serverId: "capture-prod", focusedAt: HomeTestSupport.now.addingTimeInterval(Double(-$0.offset))) }
        var cardsInput = HomeTestSupport.input(entries: entries, recent: recent)
        cardsInput.layout = .cards
        let snap = HomeListSnapshot.build(cardsInput)
        let section = snap.sections.first { $0.id == "recent" }
        XCTAssertEqual(section?.items.filter { $0.kind == .sessionCard }.count, 4)
        XCTAssertFalse(section?.items.contains { $0.agent?.id == "ny" } ?? true)
        let idleEntry = HomeTestSupport.entry("idle1", state: .idle)
        let thin = HomeListSnapshot.build(HomeTestSupport.input(entries: [idleEntry], recent: [RecentCandidate(id: "idle1", serverId: "capture-prod", focusedAt: HomeTestSupport.now)]))
        XCTAssertNil(thin.sections.first { $0.id == "recent" })
    }

    func testRowReadsTitleTimeThenStatusAndMessage() {
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix login", activity: "working", message: "running tests", updatedAt: HomeTestSupport.now.addingTimeInterval(-120))
        let data = homeTreeRowData(conv, hostName: "Mac mini", now: HomeTestSupport.now)
        XCTAssertEqual(data.title, "Fix login")
        XCTAssertEqual(data.timeText, "2m")
        XCTAssertEqual(data.activityLabel, "Working")
        XCTAssertEqual(data.message, "running tests")
        XCTAssertTrue(data.spokenLabel.contains("Fix login"))
    }

    func testOpenTabRowIsMarkedInTab() {
        let conv = HomeTestSupport.treeConversation("t1", title: "Fix", isOpen: true)
        XCTAssertTrue(homeTreeRowData(conv, hostName: "Mac mini", now: HomeTestSupport.now).inTab)
        XCTAssertFalse(homeTreeRowData(HomeTestSupport.treeConversation("t2", title: "Fix"), hostName: "Mac mini", now: HomeTestSupport.now).inTab)
    }

    func testComputersStartFoldedToSummaryAndRemember() {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t1", title: "Fix")])])
        let machine2 = HomeTestSupport.treeMachine("s2", "devbox", groups: [TreeGroup(id: "g2", label: "api", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t2", title: "Api")])])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine, machine2])))
        let foldedComputerItems = snap.sections.filter { $0.id.hasPrefix("computers") }.flatMap(\.items)
        XCTAssertEqual(foldedComputerItems.filter { $0.kind == .computerHeader }.count, 2)
        XCTAssertFalse(foldedComputerItems.contains { $0.tree != nil })
        let remembered = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine, machine2]), expandedMachines: ["s2"]))
        let rememberedComputerItems = remembered.sections.filter { $0.id.hasPrefix("computers") }.flatMap(\.items)
        XCTAssertTrue(rememberedComputerItems.contains { $0.tree?.id == "t2" })
        XCTAssertFalse(rememberedComputerItems.contains { $0.tree?.id == "t1" })
    }

    func testPhoneListsComputersAsRows() {
        let m1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t1", title: "Fix")])])
        let m2 = HomeTestSupport.treeMachine("s2", "devbox", groups: [TreeGroup(id: "g2", label: "api", kind: .hcSpace, conversations: [HomeTestSupport.treeConversation("t2", title: "Api")])])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [m1, m2]), expandedMachines: ["s1", "s2"]))
        XCTAssertEqual(snap.allItems.filter { $0.kind == .computerHeader }.map(\.title), ["Mac mini", "devbox"])
    }

    func testNonZeroCountsOnlyInListOrder() {
        let finishedTarget = RemoteSessionTarget(
            manager: .hc, name: "t9", observedAt: HomeTestSupport.now.addingTimeInterval(-3600),
            hcState: "finished", hcFinishedMs: Int(HomeTestSupport.now.addingTimeInterval(-3600).timeIntervalSince1970 * 1000),
            hcExitCode: 0, hcReason: "exited", hcTitle: "Finished build"
        )
        let finished = TreeConversation(
            id: "hc:t9", title: "Finished build", target: finishedTarget,
            updatedAt: HomeTestSupport.now.addingTimeInterval(-3600)
        )
        let machine = TreeMachine(
            server: HomeTestSupport.server("s1", "Mac mini"), connected: true, stateLabel: "Connected",
            groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [
                HomeTestSupport.treeConversation("old1", title: "Old", activity: "idle", updatedAt: HomeTestSupport.now.addingTimeInterval(-2 * 24 * 3600))
            ])],
            history: [finished]
        )
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
        XCTAssertTrue(snap.allItems.contains { $0.kind == .historyHeader && $0.count == 1 })
        XCTAssertFalse(snap.allItems.contains { $0.kind == .otherTerminals })
    }

    func testSingleComputerFlattensAndHidesHostOnSecondLine() {
        let entries = [HomeTestSupport.entry("c1")]
        let snap = HomeListSnapshot.build(HomeTestSupport.input(entries: entries))
        XCTAssertFalse(snap.allItems.contains { $0.kind == .computerHeader })
        let row = snap.allItems.compactMap(\.agent).first { $0.id == "c1" }
        XCTAssertEqual(row?.hostName, "Production")
    }
}
