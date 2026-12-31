import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// R3b (#687): the session switcher is an .insetGrouped list — Recent, then one section per computer; rows are
/// agent mark · title (headline) · status dot + word · time; the current session has the trailing checkmark. A sheet
/// with medium/large detents and a grabber on the iPhone; a panel at least 420pt wide with the search on top on iPad.
@MainActor
final class SwitcherR3bUIKitTests: XCTestCase {
    static func sessions() -> [SwitcherSession] {
        [
            SwitcherSession(id: "fix", name: "Fix login redirect", hostName: "Mac mini", isCurrent: true, agent: "claude",
                            statusWord: "Working", tone: .success, timeText: "now",
                            focusedAt: Date(timeIntervalSince1970: 500)),
            SwitcherSession(id: "rel", name: "Release notes", hostName: "Mac mini", agent: "codex",
                            statusWord: "Needs you", tone: .warning, timeText: "4m", needsYou: true,
                            focusedAt: Date(timeIntervalSince1970: 300)),
            SwitcherSession(id: "logs", name: "API logs", hostName: "devbox", agent: nil,
                            statusWord: "Idle", tone: .idle, timeText: "1h", focusedAt: Date(timeIntervalSince1970: 400)),
            SwitcherSession(id: "shell", name: "zsh", hostName: "devbox", isConnected: false,
                            focusedAt: Date(timeIntervalSince1970: 100)),
        ]
    }

    private func switcher(size: CGSize = CGSize(width: 393, height: 760), category: UIContentSizeCategory = .large,
                          theme: ShinTheme = .appDark) -> SessionSwitcherViewController {
        let vc = SessionSwitcherViewController(theme: theme, sessions: Self.sessions(), currentID: "fix")
        HostRender.host(vc, size: size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        vc.view.layoutIfNeeded()
        vc.tableView.layoutIfNeeded()
        return vc
    }

    func testInsetGroupedSectionsRecentThenComputers() {
        let vc = switcher()
        XCTAssertEqual(vc.tableView.style, .insetGrouped)
        XCTAssertEqual(vc.sections.map(\.title), ["Recent", "Mac mini", "devbox"])
        XCTAssertEqual(vc.sections[0].rows.map(\.id), ["rel", "logs", "shell"])
        XCTAssertEqual(vc.tableView.numberOfSections, 3)
        XCTAssertEqual(vc.headerTitle(forSection: 1), "Mac mini")
    }

    /// R6 (#699): section headers are the shared grouped header (footnote role) and grow at AX3.
    func testSectionHeadersUseTheScalingGroupedHeader() throws {
        let large = switcher()
        let ax3 = switcher(category: .accessibilityExtraExtraExtraLarge)
        func header(_ vc: SessionSwitcherViewController) throws -> ShinGroupedHeaderView {
            vc.tableView.scrollToRow(at: IndexPath(row: 0, section: 1), at: .bottom, animated: false)
            vc.tableView.layoutIfNeeded()
            let view = try XCTUnwrap(vc.tableView.headerView(forSection: 1) as? ShinGroupedHeaderView, "the table shows the shared header")
            return view
        }
        XCTAssertEqual(try header(large).label.text, "Mac mini")
        XCTAssertGreaterThan(try header(ax3).label.font.pointSize, try header(large).label.font.pointSize + 4)
    }

    func testRowIsMarkTitleStatusAndTimeWithTheCheckmarkOnTheCurrentSession() throws {
        let vc = switcher()
        let current = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 1)) as? SwitcherRowCell)
        XCTAssertEqual(current.accessoryType, .checkmark)
        XCTAssertEqual(current.titleLabel.text, "Fix login redirect")
        XCTAssertEqual(current.titleLabel.font.pointSize, ShinTypography.font(for: .headline, category: .large).pointSize,
                       accuracy: 0.5)
        XCTAssertEqual(current.detailLabel.attributedText?.string, "\u{25CF} Working · now")
        XCTAssertEqual(current.markView?.accessibilityLabel, "Claude Code")
        XCTAssertTrue(current.accessibilityTraits.contains(.selected), "the current session reads as selected")

        let recent = try XCTUnwrap(vc.tableView.cellForRow(at: IndexPath(row: 0, section: 0)) as? SwitcherRowCell)
        XCTAssertEqual(recent.accessoryType, .none)
        XCTAssertEqual(recent.detailLabel.attributedText?.string, "\u{25CF} Needs you · 4m · Mac mini",
                       "Recent rows name the computer when there is more than one")
        XCTAssertGreaterThanOrEqual(recent.bounds.height, 44)
    }

    func testTouchOpenedSwitcherShowsNoSelectionHighlightUntilTheArrowKeys() {
        let vc = switcher()
        XCTAssertNil(vc.tableView.indexPathForSelectedRow)
        vc.handleMoveSelection(by: 1)
        XCTAssertNotNil(vc.tableView.indexPathForSelectedRow)
    }

    func testAX3RowsWrapInsteadOfTruncating() throws {
        let vc = switcher(category: .accessibilityExtraExtraExtraLarge)
        let cell = try XCTUnwrap(vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 1)) as? SwitcherRowCell)
        XCTAssertEqual(cell.titleLabel.numberOfLines, 0)
        XCTAssertEqual(cell.detailLabel.numberOfLines, 0)
    }

    func testPhoneSheetHasMediumAndLargeDetentsWithAGrabber() throws {
        let vc = SessionSwitcherViewController(theme: .appDark, sessions: Self.sessions(), currentID: "fix")
        vc.configurePresentation(regularWidth: false)
        XCTAssertEqual(vc.modalPresentationStyle, .pageSheet)
        let sheet = try XCTUnwrap(vc.sheetPresentationController)
        XCTAssertEqual(sheet.detents.map(\.identifier), [.medium, .large])
        XCTAssertTrue(sheet.prefersGrabberVisible)
    }

    func testIPadIsAPanelAtLeast420WideWithTheSearchOnTop() {
        let vc = SessionSwitcherViewController(theme: .appDark, sessions: Self.sessions(), currentID: "fix")
        vc.configurePresentation(regularWidth: true)
        XCTAssertEqual(vc.modalPresentationStyle, .formSheet)
        XCTAssertGreaterThanOrEqual(vc.preferredContentSize.width, 420)
        HostRender.host(vc, size: vc.preferredContentSize, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertLessThanOrEqual(vc.searchField.frame.maxY, vc.tableView.frame.minY + 0.5, "search field on top")
    }
}
#endif
