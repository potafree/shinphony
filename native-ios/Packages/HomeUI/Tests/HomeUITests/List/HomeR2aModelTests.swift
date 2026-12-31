import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// R2a (#670, DESIGN.md D4 rev 2026-12-15): snapshot cards by default, List as an option, per-computer groups,
/// iPad sidebar + card dashboard.
enum R2aFixture {
    static let now = HomeTestSupport.now

    /// Mac mini (connected) with six sessions, devbox offline; one question entry on Production.
    static func tree(sessionCount: Int = 6) -> ConversationTree {
        let conversations = (0..<sessionCount).map { index in
            TreeConversation(
                id: "o\(index)", title: "Session \(index)", agent: index.isMultiple(of: 2) ? "claude" : "codex",
                activity: index == 1 ? "failed" : "working", updatedAt: now.addingTimeInterval(Double(-60 * (index + 1))),
                isOpen: true, panes: [TreePane(id: "p\(index)", title: "zsh", directory: "/Users/me/repos/app\(index)", active: true)])
        }
        let mini = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: conversations)
        ])
        let devbox = HomeTestSupport.treeMachine("s2", "devbox", groups: [], connected: false, stateLabel: "Not connected")
        return ConversationTree(machines: [mini, devbox])
    }

    static func recents(_ count: Int) -> [RecentCandidate] {
        (0..<count).map { RecentCandidate(id: "o\($0)", serverId: "s1", focusedAt: now.addingTimeInterval(Double(-$0 * 30)), connected: true) }
    }

    static let needsYou = HomeTestSupport.entry("n1", title: "Allow rm -rf build?", state: .question, message: "Allow rm -rf build?")

    static func input(
        layout: HomeLayout = .cards, presentation: HomePresentation = .full, metrics: HomeCardMetrics = .phone(accessibility: false),
        recents: Int = 6, sessionCount: Int = 6, entries: [AgentEntry] = [needsYou], snapshotTimes: [String: Date] = [:]
    ) -> HomeListInput {
        var input = HomeTestSupport.input(entries: entries, tree: tree(sessionCount: sessionCount), recent: self.recents(recents),
                                          expandedMachines: ["s1", "s2"])
        input.layout = layout
        input.presentation = presentation
        input.cardMetrics = metrics
        input.snapshotTimes = snapshotTimes
        return input
    }
}

final class HomeR2aLayoutPreferenceTests: XCTestCase {
    func testDefaultLayoutIsCardsWhenKeyAbsent() {
        XCTAssertEqual(HomeLayout.default, .cards)
        XCTAssertEqual(HomeLayout.byName(nil), .cards)
        XCTAssertEqual(HomeLayout.byName("bogus"), .cards)
        XCTAssertEqual(HomeListInput().layout, .cards)
    }

    func testListLayoutWhenSet() {
        XCTAssertEqual(HomeLayout.byName("list"), .list)
        XCTAssertEqual(HomeLayout.list.rawValue, "list")
        XCTAssertEqual(HomeLayout.allCases, [.cards, .list])
        XCTAssertEqual(HomeLayout.cards.title, "Cards")
        XCTAssertEqual(HomeLayout.list.title, "List")
    }
}

final class HomeR2aCardTests: XCTestCase {
    private func cards(_ snap: HomeListSnapshot) -> [HomeListItem] {
        snap.sections.first { $0.id == "recent" }?.items.filter { $0.kind == .sessionCard } ?? []
    }

    func testPhoneCardsCapAtFourInTwoColumns() {
        let snap = HomeListSnapshot.build(R2aFixture.input())
        let section = try? XCTUnwrap(snap.sections.first { $0.id == "recent" })
        XCTAssertEqual(section?.style, .grid(columns: 2))
        XCTAssertEqual(cards(snap).count, 4)
        XCTAssertEqual(section?.items.last?.kind, .showAll)
        XCTAssertEqual(section?.items.last?.title, "Show all")
        XCTAssertEqual(section?.title, "Continue Working")
    }

    func testShowAllExpandsTheGrid() {
        var input = R2aFixture.input()
        input.continueExpanded = true
        let snap = HomeListSnapshot.build(input)
        // Every opened/connected session (including the failed o1) is a Continue Working card once expanded.
        XCTAssertEqual(cards(snap).count, 6)
        XCTAssertFalse(snap.allItems.contains { $0.kind == .showAll })
    }

    /// TF238 (#829): an expanded grid that has more cards than the limit must offer a collapse control.
    func testExpandedGridOffersShowLess() {
        var input = R2aFixture.input()
        input.continueExpanded = true
        let snap = HomeListSnapshot.build(input)
        let recent = snap.sections.first { $0.id == "recent" }
        XCTAssertEqual(recent?.items.last?.id, "continue-show-less")
        XCTAssertEqual(recent?.items.last?.title, "Show less")
        XCTAssertFalse(recent?.items.contains { $0.kind == .showAll } == true, "Show all and Show less never coexist")
    }

    /// #883 / DESIGN.md D4: dashboard grid uses row-aligned limits (2 rows for <= 3 cols -> 6; 3 rows for 4...5
    /// cols -> 12 / 15) instead of the old fixed cap of 8.
    func testDashboardCardsCapAtEight() {
        let portrait = HomeListSnapshot.build(R2aFixture.input(
            presentation: .dashboard, metrics: .dashboard(width: 672), recents: 10, sessionCount: 10))
        XCTAssertEqual(cards(portrait).count, 6)
        XCTAssertEqual(portrait.sections.first { $0.id == "recent" }?.style, .grid(columns: 3))
        let landscapeFull = HomeListSnapshot.build(R2aFixture.input(
            presentation: .dashboard, metrics: .dashboard(width: 1366), recents: 16, sessionCount: 16))
        XCTAssertEqual(cards(landscapeFull).count, 15)
        XCTAssertEqual(landscapeFull.sections.first { $0.id == "recent" }?.style, .grid(columns: 5))
    }

    func testAccessibilitySizesUseOneColumnOfTwoCards() {
        XCTAssertEqual(HomeCardMetrics.phone(accessibility: true), HomeCardMetrics(columns: 1, limit: 2))
        XCTAssertEqual(HomeCardMetrics.phone(accessibility: false), HomeCardMetrics(columns: 2, limit: 4))
        let snap = HomeListSnapshot.build(R2aFixture.input(metrics: .phone(accessibility: true)))
        XCTAssertEqual(snap.sections.first { $0.id == "recent" }?.style, .grid(columns: 1))
        XCTAssertEqual(cards(snap).count, 2)
    }

    /// #883 / DESIGN.md D4: updated from 260pt/1...4/limit:8 to 196pt minimum (stride 208pt), 1...5 cols,
    /// row-aligned default limits (2 rows for <= 3 cols, 3 rows for 4...5 cols).
    func testDashboardColumnsFollowWidthOver260ClampedOneToFour() {
        XCTAssertEqual(homeDashboardColumns(width: 1024), 4)
        XCTAssertEqual(homeDashboardColumns(width: 1366), 5)
        XCTAssertEqual(homeDashboardColumns(width: 834), 4)
        XCTAssertEqual(homeDashboardColumns(width: 672), 3)
        XCTAssertEqual(homeDashboardColumns(width: 520), 2)
        XCTAssertEqual(homeDashboardColumns(width: 200), 1)
        XCTAssertEqual(HomeCardMetrics.dashboard(width: 1024), HomeCardMetrics(columns: 4, limit: 12))
    }

    func testCardCarriesHonestSnapshotTimeOrNone() {
        let snap = HomeListSnapshot.build(R2aFixture.input(snapshotTimes: ["o0": R2aFixture.now.addingTimeInterval(-120)]))
        let first = cards(snap).first { $0.card?.sessionId == "o0" }?.card
        XCTAssertEqual(first?.snapshotLabel, "2m ago")
        XCTAssertTrue(first?.hasSnapshot == true)
        let second = cards(snap).first { $0.card?.sessionId == "o2" }?.card
        XCTAssertNil(second?.snapshotLabel)
        XCTAssertFalse(second?.hasSnapshot ?? true)
    }

    func testCardReadsMarkTitleStatusTimeDirectoryAndHost() throws {
        let snap = HomeListSnapshot.build(R2aFixture.input())
        let card = try XCTUnwrap(cards(snap).first?.card)
        XCTAssertEqual(card.sessionId, "o0")
        XCTAssertEqual(card.title, "Session 0")
        XCTAssertEqual(card.monogram, "Cl")
        XCTAssertEqual(card.statusWord, "Working")
        XCTAssertEqual(card.tone, .success)
        XCTAssertEqual(card.timeText, "1m")
        XCTAssertEqual(card.directory, "app0")
        XCTAssertEqual(card.hostName, "Mac mini")
        XCTAssertTrue(card.spokenLabel.contains("Session 0"))
    }

    func testNeedsYouIsAStripOfAtMostThreeCards() {
        let entries = (0..<5).map { HomeTestSupport.entry("n\($0)", state: .question, message: "Allow?", since: R2aFixture.now.addingTimeInterval(Double(-$0 * 60))) }
        let snap = HomeListSnapshot.build(R2aFixture.input(entries: entries))
        let section = snap.sections.first { $0.id == "needs-you" }
        XCTAssertEqual(section?.style, .strip)
        XCTAssertEqual(section?.items.filter { $0.kind == .needsYouCard }.count, 3)
        XCTAssertEqual(section?.items.last?.kind, .needsYouMore)
        XCTAssertEqual(section?.items.last?.title, "2 more")
        let card = section?.items.first?.card
        XCTAssertEqual(card?.tone, .warning)
        XCTAssertEqual(card?.question, "Allow?")
    }
}

final class HomeR2aStructureTests: XCTestCase {
    func testNoNewSessionRowsInAnyLayout() {
        XCTAssertFalse(HomeListItemKind.allCases.map(\.rawValue).contains("newSession"))
        for layout in HomeLayout.allCases {
            for presentation in [HomePresentation.full, .sidebar, .dashboard] {
                let snap = HomeListSnapshot.build(R2aFixture.input(layout: layout, presentation: presentation, sessionCount: 0))
                XCTAssertFalse(snap.itemIds.contains { $0.hasPrefix("new-session:") }, "\(layout) \(presentation)")
            }
        }
    }

    func testCardsSectionOrderNeedsYouContinueWorkingThenOneGroupPerComputer() {
        let snap = HomeListSnapshot.build(R2aFixture.input())
        // TF239 (#832): only the four visible cards claim a slot, so the two still-working sessions hidden behind
        // "Show all" (o4, o5) fall through to the compact Working list instead of vanishing.
        XCTAssertEqual(snap.sections.map(\.id), ["needs-you", "recent", "working", "computers:s1", "computers:s2"])
        XCTAssertEqual(snap.sections.map(\.style), [.strip, .grid(columns: 2), .list, .list, .list])
        XCTAssertEqual(Set(snap.sections[2].items.compactMap { $0.tree?.id }), ["o4", "o5"])
        XCTAssertEqual(snap.sections[3].title, "Computers")
        XCTAssertNil(snap.sections[4].title)
    }

    func testListLayoutKeepsOrderWithTwoToThreeContinueRows() {
        let snap = HomeListSnapshot.build(R2aFixture.input(layout: .list))
        // Continue Working caps at 3 rows; the rest of the still-working sessions fall through to the compact
        // Working list (strictly deduped, never cards).
        XCTAssertEqual(snap.sections.map(\.id), ["needs-you", "recent", "working", "computers:s1", "computers:s2"])
        XCTAssertEqual(snap.sections.map(\.style), [.list, .list, .list, .list, .list])
        let rows = snap.sections[1].items.filter { $0.kind == .recentRow }
        XCTAssertEqual(rows.count, 3)
        XCTAssertEqual(snap.sections[1].title, "Continue Working")
        XCTAssertFalse(snap.sections[2].items.contains { $0.kind == .sessionCard })
    }

    func testComputerHeaderIsBadgeNameStatusAndAddButton() throws {
        let snap = HomeListSnapshot.build(R2aFixture.input())
        let mini = try XCTUnwrap(snap.sections[3].items.first?.computer)
        XCTAssertEqual(snap.sections[3].items.first?.kind, .computerHeader)
        XCTAssertEqual(mini.initial, "M")
        XCTAssertEqual(mini.name, "Mac mini")
        XCTAssertEqual(mini.statusWord, "Connected")
        XCTAssertEqual(mini.tone, .success)
        XCTAssertTrue(mini.canAddSession)
        XCTAssertEqual(mini.newSessionSelection, "new-session:s1")
    }

    func testOfflineComputerShowsOnlyACompactReconnectRow() throws {
        let snap = HomeListSnapshot.build(R2aFixture.input())
        let devbox = snap.sections[4].items
        XCTAssertEqual(devbox.map(\.kind), [.computerHeader, .reconnect])
        XCTAssertEqual(devbox.first?.computer?.tone, .idle)
        XCTAssertFalse(devbox.first?.computer?.canAddSession ?? true)
        XCTAssertEqual(devbox.last?.title, "Reconnect")
    }

    func testStatusTonesAreSemanticNeverAccent() {
        XCTAssertEqual(HomeStatusTone.forActivity("working"), .success)
        XCTAssertEqual(HomeStatusTone.forActivity("question"), .warning)
        XCTAssertEqual(HomeStatusTone.forActivity("blocked"), .warning)
        XCTAssertEqual(HomeStatusTone.forActivity("approval"), .warning)
        XCTAssertEqual(HomeStatusTone.forActivity("failed"), .danger)
        XCTAssertEqual(HomeStatusTone.forActivity("error"), .danger)
        XCTAssertEqual(HomeStatusTone.forActivity("idle"), .idle)
        XCTAssertEqual(HomeStatusTone.forActivity(nil), .idle)
    }

    func testSidebarListsOnlyComputers() {
        let snap = HomeListSnapshot.build(R2aFixture.input(presentation: .sidebar))
        XCTAssertEqual(snap.sections.map(\.id), ["computers:s1", "computers:s2"])
    }

    func testDashboardShowsNeedsYouAndCardsButNoComputers() {
        let snap = HomeListSnapshot.build(R2aFixture.input(presentation: .dashboard, metrics: .dashboard(width: 1024)))
        XCTAssertEqual(snap.sections.map(\.id), ["needs-you", "recent"])
        // #883 / DESIGN.md D4: 1024pt dashboard width uses 4 columns (196pt minimum, stride 208pt).
        XCTAssertEqual(snap.sections.map(\.style), [.grid(columns: 4), .grid(columns: 4)])
    }

    func testDashboardWithNoRecentsOffersStartCardPerOnlineComputer() {
        let snap = HomeListSnapshot.build(R2aFixture.input(
            presentation: .dashboard, metrics: .dashboard(width: 1024), recents: 0, sessionCount: 0))
        XCTAssertEqual(snap.sections.map(\.id), ["needs-you", "start"])
        let starts = snap.sections[1].items
        XCTAssertEqual(starts.map(\.kind), [.startSessionCard])
        XCTAssertEqual(starts.first?.title, "Start a session")
        XCTAssertEqual(starts.first?.subtitle, "Mac mini")
        XCTAssertEqual(starts.first?.selection, "new-session:s1")
    }

    func testSearchFiltersTitleDirectoryAndHost() {
        let entries = [
            HomeTestSupport.entry("a", title: "fix tap routing", directory: "/Users/me/repos/alpha", hostId: "h1", hostName: "Studio"),
            HomeTestSupport.entry("b", title: "write docs", directory: "/Users/me/repos/beta", hostId: "h2", hostName: "Laptop"),
        ]
        let input = HomeTestSupport.input(entries: entries)
        XCTAssertEqual(filterHomeListInput(input, query: "tap").entries.map(\.id), ["a"])
        XCTAssertEqual(filterHomeListInput(input, query: "beta").entries.map(\.id), ["b"])
        XCTAssertEqual(filterHomeListInput(input, query: "studio").entries.map(\.id), ["a"])
        let cards = HomeListSnapshot.build(filterHomeListInput(R2aFixture.input(entries: []), query: "mac mini"))
        XCTAssertEqual(cards.sections.first { $0.id == "recent" }?.items.filter { $0.kind == .sessionCard }.count, 4)
        let none = HomeListSnapshot.build(filterHomeListInput(R2aFixture.input(entries: []), query: "zzz-nothing"))
        XCTAssertNil(none.sections.first { $0.id == "recent" })
    }

    func testGridColumnsNeverCrossTheHinge() {
        let plain = homeGridColumns(width: 800, columns: 3, spacing: 12, fold: nil)
        XCTAssertEqual(plain.count, 3)
        XCTAssertEqual(plain.first?.lowerBound ?? -1, 0, accuracy: 0.01)
        XCTAssertEqual(plain.last?.upperBound ?? -1, 800, accuracy: 0.01)
        let fold: ClosedRange<CGFloat> = 540...574
        let split = homeGridColumns(width: 1114, columns: 4, spacing: 12, fold: fold)
        XCTAssertEqual(split.count, 4)
        for column in split {
            XCTAssertTrue(column.upperBound <= fold.lowerBound || column.lowerBound >= fold.upperBound, "\(column) crosses \(fold)")
        }
        XCTAssertEqual(split.filter { $0.upperBound <= fold.lowerBound }.count, 2)
    }
}
