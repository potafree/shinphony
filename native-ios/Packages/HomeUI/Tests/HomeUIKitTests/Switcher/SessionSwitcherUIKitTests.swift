import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

final class FakeRenamer: SessionRenaming {
    var calls: [(String, String)] = []
    func renameSession(id: String, to name: String) { calls.append((id, name)) }
}

@MainActor
final class SessionSwitcherUIKitTests: XCTestCase {
    private func sessions() -> [SwitcherSession] {
        [
            SwitcherSession(id: "a", name: "Alpha", hostName: "Mac mini"),
            SwitcherSession(id: "b", name: "Beta", hostName: "devbox"),
            SwitcherSession(id: "c", name: "Gamma", hostName: "Mac mini")
        ]
    }

    private func makeSwitcher(current: String = "a", renamer: SessionRenaming? = nil) -> SessionSwitcherViewController {
        let vc = SessionSwitcherViewController(theme: .shinphonyDark, sessions: sessions(), currentID: current, renamer: renamer)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: .dark)
        return vc
    }

    func testKeyCommandsRegisteredWithTitles() {
        let vc = makeSwitcher()
        let commands = vc.keyCommands ?? []
        let byInput = Dictionary(uniqueKeysWithValues: commands.map { ($0.input, $0) })
        XCTAssertEqual(Set(byInput.keys), ["k", "[", "\u{F700}", "\u{F701}", "\r"])
        for command in commands { XCTAssertFalse(command.title.isEmpty, command.input ?? "?") }
        XCTAssertTrue(byInput["k"]?.modifierFlags.contains(.command) == true)
        XCTAssertTrue(byInput["["]?.modifierFlags.contains(.command) == true)
    }

    func testOpenSwitcherStartsSelectionOnPreviousSession() {
        let vc = makeSwitcher(current: "b")
        vc.tracker.switchTo("a")
        vc.applySessions(sessions(), currentID: "b")
        XCTAssertEqual(vc.selectedSessionID, "a")
        XCTAssertEqual(vc.filteredSessions.first?.id, "a")
    }

    func testSelectingRowSwitchesAndDismissesSearchKeyboard() {
        var selected: String?
        let vc = SessionSwitcherViewController(theme: .shinphonyDark, sessions: sessions(), currentID: "a") { selected = $0 }
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: .dark)
        vc.searchField.becomeFirstResponder()
        vc.selectSession(atFilteredIndex: 0)
        XCTAssertEqual(selected, vc.filteredSessions.first?.id)
        XCTAssertFalse(vc.searchField.isFirstResponder)
    }

    func testEmptySearchStateShowsNoMatches() {
        let vc = makeSwitcher()
        vc.applyFilter("zzz-no-match")
        XCTAssertTrue(vc.filteredSessions.isEmpty)
        XCTAssertFalse(vc.emptyLabel.isHidden)
        XCTAssertEqual(vc.emptyLabel.text, "No matches")
        vc.applyFilter("")
        XCTAssertTrue(vc.emptyLabel.isHidden)
    }

    func testFilterMatchesByNameAndHostCaseInsensitiveInUI() {
        let vc = makeSwitcher()
        vc.applyFilter("BETA")
        XCTAssertEqual(vc.filteredSessions.map(\.id), ["b"])
        vc.applyFilter("mac mini")
        // R3b: the current session stays in its computer's section (with the checkmark).
        XCTAssertEqual(Set(vc.filteredSessions.map(\.id)), ["a", "c"])
    }

    func testRenameCallsRenamerOnceAndRefreshesRowAndTitleInOneApply() {
        let renamer = FakeRenamer()
        let vc = makeSwitcher(current: "a", renamer: renamer)
        XCTAssertTrue(vc.renameSession(id: "a", to: "Alpha Renamed"))
        XCTAssertEqual(renamer.calls.count, 1)
        XCTAssertEqual(renamer.calls.first?.0, "a")
        XCTAssertEqual(renamer.calls.first?.1, "Alpha Renamed")
        XCTAssertEqual(vc.sessions.first { $0.id == "a" }?.name, "Alpha Renamed")
        XCTAssertEqual(vc.terminalTitle, "Alpha Renamed")
        XCTAssertFalse(vc.renameSession(id: "missing", to: "Nope"))
        XCTAssertEqual(renamer.calls.count, 1)

        XCTAssertFalse(vc.renameSession(id: "a", to: "\u{202E}\u{0007}\n"))
        XCTAssertEqual(renamer.calls.count, 1)
        XCTAssertEqual(vc.sessions.first { $0.id == "a" }?.name, "Alpha Renamed")
    }

    func testContextMenuHasRenameAction() {
        let vc = makeSwitcher()
        let actions = vc.contextMenuActions(forFilteredIndex: 0)
        XCTAssertTrue(actions.contains { $0.title == "Rename" })
        XCTAssertTrue(actions.contains { $0.title == "Open" })
    }

    func testSizeClassSwitchesBetweenSheetAndRightColumn() {
        XCTAssertEqual(SessionSwitcherViewController.presentationKind(horizontalSizeClass: .compact), .sheet)
        XCTAssertEqual(SessionSwitcherViewController.presentationKind(horizontalSizeClass: .regular), .rightColumn)
    }

    func testKeyboardPreviousCommandGoesToPreviousSession() {
        let vc = makeSwitcher(current: "a")
        vc.tracker.switchTo("b")
        var jumped: String?
        vc.onPreviousSession = { jumped = $0 }
        vc.handlePreviousCommand()
        XCTAssertEqual(jumped, "a")
        XCTAssertEqual(vc.tracker.currentID, "a")
    }

    func testLongPressTitleGoesToPreviousSession() {
        var tracker = PreviousSessionTracker(currentID: "a")
        tracker.switchTo("b")
        let control = SessionSwitcherTitleControl()
        var went: String?
        control.onLongPressPrevious = { went = tracker.goToPrevious() }
        control.goToPreviousFromTitle()
        XCTAssertEqual(went, "a")
        XCTAssertTrue(control.gestureRecognizers?.contains { $0 is UILongPressGestureRecognizer } == true)
    }

    func testArrowAndReturnCommandsMoveAndPickRow() {
        var selected: String?
        let vc = SessionSwitcherViewController(theme: .shinphonyDark, sessions: sessions(), currentID: "a") { selected = $0 }
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: .dark)
        let first = vc.selectedIndex
        vc.handleMoveSelection(by: 1)
        XCTAssertEqual(vc.selectedIndex, first + 1)
        vc.handleMoveSelection(by: -1)
        XCTAssertEqual(vc.selectedIndex, first)
        vc.handleReturnCommand()
        XCTAssertEqual(selected, vc.filteredSessions[first].id)
    }

    /// R3b: the current session carries the trailing checkmark; the keyboard selection is a separate highlight.
    func testCheckmarkFollowsIsCurrentNotSelection() {
        let vc = makeSwitcher()
        vc.tableView.layoutIfNeeded()
        let selectedCell = vc.tableView.cellForRow(at: vc.indexPath(forFilteredIndex: vc.selectedIndex))
        XCTAssertNotEqual(selectedCell?.accessoryType, .checkmark)
        XCTAssertNotEqual(vc.selectedSessionID, "a")
        let checked = vc.tableView.visibleCells.filter { $0.accessoryType == .checkmark }
        XCTAssertEqual(checked.count, 1)
        XCTAssertEqual(checked.first?.accessibilityIdentifier, "switcher.row.a")
    }

    func testArrowDownMovesSelectionWhileCheckmarkStaysPut() {
        let vc = makeSwitcher()
        vc.tableView.layoutIfNeeded()
        let before = vc.selectedIndex
        vc.handleMoveSelection(by: 1)
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(vc.selectedIndex, before + 1)
        XCTAssertEqual(vc.tableView.indexPathForSelectedRow, vc.indexPath(forFilteredIndex: before + 1))
        XCTAssertEqual(vc.tableView.visibleCells.filter { $0.accessoryType == .checkmark }.count, 1, "the checkmark stays on the current row")
    }

    func testListBackgroundBelowRowsEqualsListSurfaceDarkAndLight() {
        for theme in [ShinTheme.shinphonyDark, ShinTheme.solarizedLight] {
            let vc = HomeListViewController(theme: theme)
            vc.loadViewIfNeeded()
            let expected = theme.canvas.uiColor
            XCTAssertTrue(UIColorEquality(vc.collectionView.backgroundColor, expected), theme.isDark ? "dark" : "light")
            XCTAssertTrue(UIColorEquality(vc.view.backgroundColor, expected))
            XCTAssertTrue(UIColorEquality(vc.listBackgroundViewColor(), expected))
            XCTAssertFalse(UIColorEquality(vc.collectionView.backgroundColor, .black))
        }
    }

    private func UIColorEquality(_ lhs: UIColor?, _ rhs: UIColor?) -> Bool {
        guard let lhs, let rhs else { return lhs == nil && rhs == nil }
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var rr: CGFloat = 0, rg: CGFloat = 0, rb: CGFloat = 0, ra: CGFloat = 0
        guard lhs.getRed(&lr, green: &lg, blue: &lb, alpha: &la), rhs.getRed(&rr, green: &rg, blue: &rb, alpha: &ra) else { return false }
        return abs(lr - rr) < 0.001 && abs(lg - rg) < 0.001 && abs(lb - rb) < 0.001 && abs(la - ra) < 0.001
    }

    func testPerfOpeningSwitcherFirstLayoutWithin16ms() throws {
        try perfBudgetGate()
        let many = (0..<100).map { SwitcherSession(id: "s\($0)", name: "Session \($0)", hostName: "Mac mini", isCurrent: $0 == 0) }
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<5 {
            let start = Date()
            let vc = SessionSwitcherViewController(theme: .shinphonyDark, sessions: many, currentID: "s0")
            _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: .dark)
            vc.view.layoutIfNeeded()
            best = min(best, Date().timeIntervalSince(start) * 1000)
        }
        print(String(format: "PERF_BUDGET name=switcher-open-first-layout best_ms=%.3f budget_ms=16", best))
        XCTAssertLessThanOrEqual(best, 16)
    }
}

private func perfBudgetGate() throws {
#if os(macOS) || targetEnvironment(macCatalyst)
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
#endif
}
#endif
