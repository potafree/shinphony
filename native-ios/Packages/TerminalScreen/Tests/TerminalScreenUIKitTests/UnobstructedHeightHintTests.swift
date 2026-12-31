#if canImport(UIKit)
import HostRender
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

/// TF-239 §1.4.7 / §3.1 P1-3: the page tells the terminal the height it would
/// have with no keyboard or Composer on screen, so a first layout or a
/// rotation while the keyboard is already up latches the full rows at once and
/// the first keyboard close sends no `SIGWINCH`.
///
/// The host cannot raise a real keyboard, so the page exposes
/// `keyboardOverlapOverrideForTesting`; the tests shorten the page by the same
/// overlap (as the keyboard would) and hand the overlap in.
@MainActor
final class UnobstructedHeightHintTests: XCTestCase {
    private let firstLayoutOverlap: CGFloat = 300
    private let rotationOverlap: CGFloat = 260

    /// The full rows a keyboard-down page latches, for the same device width.
    private func fullRows(device: HostRender.Device, size: CGSize) throws -> Int {
        let page = try PageFixtures.page(device: device)
        HostRender.host(page, size: size, theme: .dark)
        PageFixtures.settle(page.view)
        return page.terminalView.terminal.rows
    }

    /// A page opened with the keyboard already up reports the full unobstructed
    /// rows synchronously (SP-15); closing the keyboard adds no report because
    /// the grid was already full.
    func testFirstLayoutWithKeyboardUpUsesHintRows() throws {
        let device = HostRender.Device.iPhone
        let fullSize = device.size
        let visibleSize = CGSize(width: fullSize.width, height: fullSize.height - firstLayoutOverlap)

        let page = try PageFixtures.page(device: device)
        page.keyboardOverlapOverrideForTesting = firstLayoutOverlap
        var reports: [(cols: Int, rows: Int)] = []
        page.terminalView.onResize = { reports.append(($0, $1)) }
        HostRender.host(page, size: visibleSize, theme: .dark)
        PageFixtures.settle(page.view)

        let unobstructedRows = try fullRows(device: device, size: fullSize)
        XCTAssertFalse(reports.isEmpty, "the first layout reports synchronously (SP-15)")
        XCTAssertEqual(reports.first?.rows, unobstructedRows,
                       "the first report uses the full unobstructed rows, not the short visible rows")

        // The keyboard closes: the page returns to its full height, the grid is
        // already latched at the full rows, so no further report may leave.
        page.keyboardOverlapOverrideForTesting = 0
        HostRender.host(page, size: fullSize, theme: .dark)
        PageFixtures.settle(page.view)
        XCTAssertEqual(reports.count, 1, "closing the keyboard sends 0 more reports")
    }

    /// Rotating while the keyboard is up resets the latch (the width changed)
    /// and must latch the full rotated rows in one report; the later keyboard
    /// close adds nothing. An iPad keeps a useful terminal height once the
    /// keyboard takes its 260 pt in landscape.
    func testRotationWithKeyboardUpUsesHintRows() throws {
        let device = HostRender.Device.iPad
        let portrait = device.size
        let landscape = CGSize(width: portrait.height, height: portrait.width)
        let portraitUp = CGSize(width: portrait.width, height: portrait.height - rotationOverlap)
        let landscapeUp = CGSize(width: landscape.width, height: landscape.height - rotationOverlap)

        let page = try PageFixtures.page(device: device)
        page.keyboardOverlapOverrideForTesting = rotationOverlap
        // Portrait with the keyboard already up: the first layout latches the
        // full portrait rows. Watch only from here, so the count is rotation +
        // keyboard close.
        HostRender.host(page, size: portraitUp, theme: .dark)
        PageFixtures.settle(page.view)
        var reports: [(cols: Int, rows: Int)] = []
        page.terminalView.onResize = { reports.append(($0, $1)) }

        HostRender.host(page, size: landscapeUp, theme: .dark)
        PageFixtures.settle(page.view)
        page.terminalView.controller.flushPendingResizeReport()

        let rotatedRows = try fullRows(device: device, size: landscape)
        XCTAssertEqual(reports.count, 1, "one report for the rotation")
        XCTAssertEqual(reports.first?.rows, rotatedRows,
                       "the rotated report uses the full rotated rows, not the short visible rows")

        page.keyboardOverlapOverrideForTesting = 0
        HostRender.host(page, size: landscape, theme: .dark)
        PageFixtures.settle(page.view)
        page.terminalView.controller.flushPendingResizeReport()
        XCTAssertEqual(reports.count, 1, "closing the keyboard after rotation sends 0 more reports")
    }
}
#endif
