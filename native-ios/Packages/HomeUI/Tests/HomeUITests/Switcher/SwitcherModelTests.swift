import Foundation
import XCTest
@testable import HomeUI

final class SwitcherModelTests: XCTestCase {

    func testAliasHostAncestorAndAddressSearchKeepRecentOrdering() {
        let rows = [
            SwitcherSession(id: "one", name: "Project", hostName: "Studio", agent: "agy", ancestry: ["Parent"], address: "peer/t1"),
            SwitcherSession(id: "two", name: "Other", hostName: "Desk", agent: "pi"),
            SwitcherSession(id: "three", name: "Third", hostName: "Desk", isCurrent: true)
        ]
        for query in ["Antigravity", "Studio", "Parent", "peer/t1"] {
            XCTAssertEqual(filterSwitcherSessions(rows, query: query).map(\.id), ["one"])
        }
        XCTAssertEqual(filterSwitcherSessions(rows, query: "π").map(\.id), ["two"])
        XCTAssertEqual(switcherSections(rows, query: "").first?.kind, .recent)
    }


    private func session(_ id: String, name: String, host: String = "Mac mini", connected: Bool = true, current: Bool = false) -> SwitcherSession {
        SwitcherSession(id: id, name: name, hostName: host, isConnected: connected, isCurrent: current)
    }

    func testFilterMatchesBySessionNameCaseInsensitive() {
        let sessions = [session("a", name: "Deploy Logs"), session("b", name: "build"), session("c", name: "deploy shell")]
        XCTAssertEqual(filterSwitcherSessions(sessions, query: "DEPLOY").map(\.id), ["a", "c"])
        XCTAssertEqual(filterSwitcherSessions(sessions, query: "  logs ").map(\.id), ["a"])
    }

    func testFilterMatchesByHostCaseInsensitive() {
        let sessions = [session("a", name: "one", host: "Mac mini"), session("b", name: "two", host: "devbox"), session("c", name: "three", host: "MAC STUDIO")]
        XCTAssertEqual(filterSwitcherSessions(sessions, query: "mac").map(\.id), ["a", "c"])
        XCTAssertEqual(filterSwitcherSessions(sessions, query: "DEVBOX").map(\.id), ["b"])
    }

    func testFilterEmptyQueryReturnsAllAndNoMatchReturnsEmpty() {
        let sessions = [session("a", name: "one"), session("b", name: "two")]
        XCTAssertEqual(filterSwitcherSessions(sessions, query: "").map(\.id), ["a", "b"])
        XCTAssertEqual(filterSwitcherSessions(sessions, query: "   ").map(\.id), ["a", "b"])
        XCTAssertTrue(filterSwitcherSessions(sessions, query: "zzz").isEmpty)
        XCTAssertEqual(switcherEmptyText, "No matches")
    }

    func testPreviousSessionTrackingReturnsToA() {
        var tracker = PreviousSessionTracker(currentID: "a")
        tracker.switchTo("b")
        XCTAssertEqual(tracker.currentID, "b")
        XCTAssertEqual(tracker.previousID, "a")
        XCTAssertEqual(tracker.goToPrevious(), "a")
        XCTAssertEqual(tracker.currentID, "a")
        XCTAssertEqual(tracker.previousID, "b")
    }

    func testPreviousSessionSurvivesRename() {
        var tracker = PreviousSessionTracker(currentID: "a")
        tracker.switchTo("b")
        var sessions = [session("a", name: "Alpha"), session("b", name: "Beta", current: true)]
        sessions[0] = session("a", name: "Alpha Renamed")
        XCTAssertEqual(tracker.previousID, "a")
        XCTAssertEqual(tracker.resolvePrevious(in: sessions)?.name, "Alpha Renamed")
        XCTAssertEqual(tracker.goToPrevious(), "a")
    }

    func testSwitchToSameSessionKeepsPrevious() {
        var tracker = PreviousSessionTracker(currentID: "a")
        tracker.switchTo("b")
        tracker.switchTo("b")
        XCTAssertEqual(tracker.previousID, "a")
        var fresh = PreviousSessionTracker(currentID: "a")
        XCTAssertNil(fresh.goToPrevious())
    }

    func testKeyCommandSpecsHaveTitlesForAllFiveCommands() {
        XCTAssertEqual(switcherKeyCommandSpecs.count, 5)
        XCTAssertEqual(Set(switcherKeyCommandSpecs.map(\.input)), ["k", "[", "\u{F700}", "\u{F701}", "\r"])
        for spec in switcherKeyCommandSpecs { XCTAssertFalse(spec.title.isEmpty, spec.input) }
        XCTAssertEqual(switcherKeyCommandSpecs.first { $0.input == "k" }?.requiresCommand, true)
        XCTAssertEqual(switcherKeyCommandSpecs.first { $0.input == "[" }?.requiresCommand, true)
        XCTAssertEqual(Set(switcherKeyCommandSpecs.map(\.title)).count, 5)
    }

    func testSizeClassSwitchesBetweenSheetAndRightColumn() {
        XCTAssertEqual(SwitcherPresentationKind(horizontalSizeClassRegular: false), .sheet)
        XCTAssertEqual(SwitcherPresentationKind(horizontalSizeClassRegular: true), .rightColumn)
    }

    func testSwitcherOrderingExcludesCurrentPutsPreviousFirstConnectedFirst() {
        let sessions = [
            session("cur", name: "Current", current: true),
            session("off", name: "Offline", connected: false),
            session("prev", name: "Previous"),
            session("on", name: "Online")
        ]
        XCTAssertEqual(switcherOrderedSessions(sessions, previousID: "prev").map(\.id), ["prev", "on", "off"])
    }

    func testPerfFiltering1000SessionsWithin4ms() throws {
        try perfBudgetGate()
        let sessions = (0..<1000).map { SwitcherSession(id: "s\($0)", name: "Session \($0)", hostName: $0 % 3 == 0 ? "Mac mini" : "devbox") }
        var samples: [Double] = []
        for _ in 0..<20 {
            let start = Date()
            _ = filterSwitcherSessions(sessions, query: "session 99")
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        samples.sort()
        let p95 = samples[Int(Double(samples.count) * 0.95) - 1]
        print(String(format: "PERF_BUDGET name=switcher-filter-1000 p95_ms=%.3f budget_ms=4", p95))
        XCTAssertLessThanOrEqual(p95, 4)
    }

    private func perfBudgetGate() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
    }

    // MARK: - R3b (#687): Recent, then one section per computer

    private func open(_ id: String, host: String = "Mac mini", connected: Bool = true, needsYou: Bool = false,
                      focused: Double? = nil, current: Bool = false) -> SwitcherSession {
        SwitcherSession(id: id, name: id.uppercased(), hostName: host, isConnected: connected, isCurrent: current,
                        needsYou: needsYou, focusedAt: focused.map { Date(timeIntervalSince1970: $0) })
    }

    func testRecentOrdersNeedsYouThenConnectedThenRestByLastFocusAndCapsAtFour() {
        let sessions = [
            open("cur", focused: 999, current: true),
            open("off1", host: "devbox", connected: false, focused: 900),
            open("con1", focused: 100),
            open("con2", host: "devbox", focused: 300),
            open("ny", connected: false, needsYou: true, focused: 50),
            open("off2", connected: false, focused: 10),
        ]
        let sections = switcherSections(sessions, query: "")
        XCTAssertEqual(sections.map(\.kind), [.recent, .computer("Mac mini"), .computer("devbox")])
        XCTAssertEqual(sections[0].title, "Recent")
        XCTAssertEqual(sections[0].rows.map(\.id), ["ny", "con2", "con1", "off1"], "needs you, connected, rest; current left out")
        XCTAssertEqual(sections[1].title, "Mac mini")
        XCTAssertEqual(sections[1].rows.map(\.id), ["cur", "con1", "ny", "off2"], "the current session stays in its computer")
        XCTAssertEqual(sections[2].rows.map(\.id), ["off1", "con2"])
    }

    func testRecentIsHiddenWithFewerThanThreeOpenTabs() {
        let sections = switcherSections([open("a", current: true), open("b")], query: "")
        XCTAssertEqual(sections.map(\.kind), [.computer("Mac mini")])
    }

    func testSearchShowsOnlyComputerSectionsOfTheMatches() {
        let sessions = [open("alpha", current: true), open("beta", host: "devbox"), open("gamma")]
        let sections = switcherSections(sessions, query: "a")
        XCTAssertFalse(sections.contains { $0.kind == .recent })
        XCTAssertEqual(switcherSections(sessions, query: "devbox").flatMap(\.rows).map(\.id), ["beta"])
        XCTAssertTrue(switcherSections(sessions, query: "zzz").isEmpty)
    }

    func testHostChipOnlyWithMoreThanOneComputer() {
        XCTAssertFalse(switcherShowsHostChip([open("a"), open("b")]))
        XCTAssertTrue(switcherShowsHostChip([open("a"), open("b", host: "devbox")]))
    }

    func testRowDetailIsStatusWordAndTime() {
        var row = open("a")
        row.statusWord = "Working"
        row.timeText = "2m"
        XCTAssertEqual(switcherDetailText(row, hostChip: false), "Working · 2m")
        XCTAssertEqual(switcherDetailText(row, hostChip: true), "Working · 2m · Mac mini")
        row.statusWord = nil
        row.timeText = nil
        XCTAssertEqual(switcherDetailText(row, hostChip: false), "Connected", "falls back to the connection word")
        XCTAssertEqual(switcherDetailText(open("b", connected: false), hostChip: false), "Offline")
    }
}
