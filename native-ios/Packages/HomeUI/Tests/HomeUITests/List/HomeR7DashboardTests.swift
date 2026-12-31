import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// R7 (#702, iPad B round-03): the dashboard says "Add computer" only when there are no computers at all.
final class HomeR7DashboardModelTests: XCTestCase {
    private func dashboard(_ input: HomeListInput) -> HomeListSnapshot {
        var input = input
        input.presentation = .dashboard
        input.cardMetrics = .dashboard(width: 1024)
        return HomeListSnapshot.build(input)
    }

    func testNoComputersShowsAddComputer() {
        let snap = dashboard(HomeTestSupport.input())
        XCTAssertEqual(snap.itemIds, ["empty-home"])
        XCTAssertEqual(snap.allItems.first?.title, "Add computer")
    }

    func testComputersNoneConnectedShowsACardPerComputer() throws {
        let mini = HomeTestSupport.treeMachine("s1", "M3 Host", groups: [], connected: false, stateLabel: "Not connected")
        let lab = HomeTestSupport.treeMachine("s2", "Lab", groups: [], connected: false,
                                              stateLabel: ConversationTree.tapToConnectLabel)
        let snap = dashboard(HomeTestSupport.input(tree: ConversationTree(machines: [mini, lab])))
        XCTAssertFalse(snap.itemIds.contains("empty-home"), "computers exist: never 'Add your first computer'")
        XCTAssertEqual(snap.sections.map(\.id), ["computers-offline"])
        let section = try XCTUnwrap(snap.sections.first)
        XCTAssertEqual(section.title, "Computers")
        // #883 / DESIGN.md D4: 1024pt dashboard width resolves to 4 columns (196pt minimum, stride 208pt).
        XCTAssertEqual(section.style, .grid(columns: 4))
        XCTAssertEqual(section.items.map(\.kind), [.computerCard, .computerCard])
        XCTAssertEqual(section.items.map(\.id), ["connect:s1", "connect:s2"])
        XCTAssertEqual(section.items.map(\.title), ["M3 Host", "Lab"])
        // The card says the state; the action word says what a tap does ("Tap to connect" would repeat it).
        XCTAssertEqual(section.items.map { $0.computer?.statusWord }, ["Not connected", "Not connected"])
        // An offline computer reconnects; one that asks for trust or a password connects.
        XCTAssertEqual(section.items.map(\.subtitle), ["Reconnect", "Connect"])
        XCTAssertEqual(section.items.map(\.selection), ["connect:s1", "connect:s2"])
    }

    func testDeclaredComputersWithoutTreeAlsoGetCards() {
        let input = HomeTestSupport.input(computers: [HomeComputerInput(id: "h1", name: "Studio", stateLabel: "Not connected")])
        let snap = dashboard(input)
        XCTAssertEqual(snap.allItems.map(\.kind), [.computerCard])
        XCTAssertEqual(snap.allItems.first?.subtitle, "Connect")
    }

    func testConnectedComputerWithoutRecentsOffersStartCards() {
        let mini = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [])
        let snap = dashboard(HomeTestSupport.input(tree: ConversationTree(machines: [mini])))
        XCTAssertEqual(snap.sections.map(\.id), ["start"])
        XCTAssertEqual(snap.allItems.map(\.kind), [.startSessionCard])
        XCTAssertEqual(snap.allItems.first?.selection, "new-session:s1")
    }

    func testPhoneAndSidebarStillShowTheirOwnEmptyState() {
        var input = HomeTestSupport.input()
        input.presentation = .full
        XCTAssertEqual(HomeListSnapshot.build(input).itemIds, ["empty-home"])
    }

    /// #883 (PR 1B, DESIGN.md D4): dashboard grid uses 196pt minimum card width (stride 208pt, 1...5 cols;
    /// AX 320pt, 1...3 cols) with row-aligned limits (2 rows for <= 3 cols, 3 rows for 4...5 cols);
    /// iPhone `HomeCardMetrics.phone` stays untouched.
    func testDashboardColumnsAndRowAlignedLimitsAcrossPadAndDuoWidths() {
        XCTAssertEqual(homeDashboardMinimumCardWidth, 196)
        XCTAssertEqual(homeCardMinimumWidth, 196)
        XCTAssertEqual(homeCardAccessibilityMinimumWidth, 320)

        let standardCases: [(CGFloat, Int, Int, String)] = [
            (200, 1, 2, "narrow 1 col"),
            (392, 2, 4, "iPad mini 8.3 portrait split"),
            (482, 2, 4, "iPad 11 portrait split"),
            (537, 2, 4, "iPhone Duo unfolded dashboard"),
            (672, 3, 6, "iPad 13 portrait split (3x2)"),
            (794, 3, 6, "iPad 11 portrait full (3x2)"),
            (820, 4, 12, "iPad 11 Air landscape split (4x3)"),
            (834, 4, 12, "iPad 11 Pro landscape split (4x3)"),
            (1016, 4, 12, "iPad 13 landscape split (4x3)"),
            (1154, 5, 15, "iPad 11 landscape full (5x3)"),
            (1336, 5, 15, "iPad 13 landscape full (5x3)"),
        ]
        for (width, expectedCols, expectedLimit, label) in standardCases {
            XCTAssertEqual(homeDashboardColumns(width: width), expectedCols, label)
            XCTAssertEqual(
                HomeCardMetrics.dashboard(width: width),
                HomeCardMetrics(columns: expectedCols, limit: expectedLimit),
                label)
        }

        let axCases: [(CGFloat, Int, Int, String)] = [
            (482, 1, 2, "AX3 iPad 11 portrait split"),
            (672, 2, 4, "AX3 iPad 13 portrait split"),
            (1016, 3, 6, "AX3 iPad 13 landscape split"),
            (1336, 3, 6, "AX3 iPad 13 landscape full clamped to 3"),
        ]
        for (width, expectedCols, expectedLimit, label) in axCases {
            XCTAssertEqual(homeDashboardColumns(width: width, accessibility: true), expectedCols, label)
            XCTAssertEqual(
                HomeCardMetrics.dashboard(width: width, accessibility: true),
                HomeCardMetrics(columns: expectedCols, limit: expectedLimit),
                label)
        }

        // iPhone HomeCardMetrics.phone must remain 100% untouched (2x2 / AX 1x2).
        XCTAssertEqual(HomeCardMetrics.phone(accessibility: false), HomeCardMetrics(columns: 2, limit: 4))
        XCTAssertEqual(HomeCardMetrics.phone(accessibility: true), HomeCardMetrics(columns: 1, limit: 2))
    }

    /// #883 (PR 1B): unexpanded Needs You on `.dashboard` caps cleanly to 1 exact row (`columns` items total):
    /// `count <= columns` renders all `count` cards with 0 "more"; `count > columns` renders `columns - 1` cards
    /// plus 1 "N more" card so row 1 never wraps an orphan onto row 2.
    func testDashboardNeedsYouUnexpandedNeverWrapsOrphanMoreCardToSecondRow() throws {
        func buildNeedsYou(count: Int, width: CGFloat, expanded: Bool = false) -> HomeListSection? {
            let entries = (0..<count).map { index in
                HomeTestSupport.entry(
                    "ny-\(index)", title: "Question \(index)", state: .question, message: "Approve step \(index)?",
                    since: HomeTestSupport.now.addingTimeInterval(Double(-index * 60)))
            }
            var input = HomeTestSupport.input(entries: entries)
            input.presentation = .dashboard
            input.cardMetrics = .dashboard(width: width)
            input.needsYouExpanded = expanded
            return HomeListSnapshot.build(input).sections.first { $0.id == "needs-you" }
        }

        // 3 items at 3 cols -> 3 cards, 0 "more"
        let threeAtThree = try XCTUnwrap(buildNeedsYou(count: 3, width: 672))
        XCTAssertEqual(threeAtThree.style, .grid(columns: 3))
        XCTAssertEqual(threeAtThree.items.filter { $0.kind == .needsYouCard }.count, 3)
        XCTAssertFalse(threeAtThree.items.contains { $0.kind == .needsYouMore })

        // 4 items at 4 cols -> 4 cards, 0 "more"
        let fourAtFour = try XCTUnwrap(buildNeedsYou(count: 4, width: 1016))
        XCTAssertEqual(fourAtFour.style, .grid(columns: 4))
        XCTAssertEqual(fourAtFour.items.filter { $0.kind == .needsYouCard }.count, 4)
        XCTAssertFalse(fourAtFour.items.contains { $0.kind == .needsYouMore })

        // 5 items at 3 cols -> 2 cards + "3 more" (3 items total = exact 1 row)
        let fiveAtThree = try XCTUnwrap(buildNeedsYou(count: 5, width: 672))
        XCTAssertEqual(fiveAtThree.style, .grid(columns: 3))
        XCTAssertEqual(fiveAtThree.items.count, 3)
        XCTAssertEqual(fiveAtThree.items.filter { $0.kind == .needsYouCard }.count, 2)
        XCTAssertEqual(fiveAtThree.items.last?.kind, .needsYouMore)
        XCTAssertEqual(fiveAtThree.items.last?.title, "3 more")
        XCTAssertEqual(fiveAtThree.items.last?.count, 3)

        // 3 items at 2 cols -> 1 card + "2 more" (2 items total = exact 1 row)
        let threeAtTwo = try XCTUnwrap(buildNeedsYou(count: 3, width: 482))
        XCTAssertEqual(threeAtTwo.style, .grid(columns: 2))
        XCTAssertEqual(threeAtTwo.items.count, 2)
        XCTAssertEqual(threeAtTwo.items.filter { $0.kind == .needsYouCard }.count, 1)
        XCTAssertEqual(threeAtTwo.items.last?.kind, .needsYouMore)
        XCTAssertEqual(threeAtTwo.items.last?.title, "2 more")

        // Expanded shows all cards with 0 "more"
        let expandedFive = try XCTUnwrap(buildNeedsYou(count: 5, width: 672, expanded: true))
        XCTAssertEqual(expandedFive.items.filter { $0.kind == .needsYouCard }.count, 5)
        XCTAssertFalse(expandedFive.items.contains { $0.kind == .needsYouMore })
    }
}
