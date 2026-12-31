#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

/// #898: the lazy-history overlay: opaque terminal surface, "Load older history", "↓ Back to Live".
@MainActor
final class HcHistoryViewControllerUIKitTests: XCTestCase {
    private func make(_ state: HcHistoryState, theme: ShinTheme = .shinphonyDark) -> HcHistoryViewController {
        let controller = HcHistoryViewController(theme: theme)
        controller.apply(state)
        return controller
    }

    private func state(text: String = "alpha\nbeta\ngamma", hasMore: Bool = true, newOutput: Bool = false,
                       isFetching: Bool = false) -> HcHistoryState {
        HcHistoryState(text: text, requestedLines: 200, lineCount: 3, hasMore: hasMore, newOutput: newOutput,
                       isFetching: isFetching, liveGeneration: 0)
    }

    private func host(_ controller: UIViewController, category: UIContentSizeCategory = .large) {
        HostRender.host(controller, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: category)
        PageFixtures.settle(controller.view)
    }

    func testShowsTranscriptOnOpaqueTerminalSurfaceAndLoadOlderWhenMoreExists() {
        let controller = make(state())
        host(controller)
        XCTAssertEqual(controller.textView.text, "alpha\nbeta\ngamma")
        XCTAssertFalse(controller.textView.isEditable)
        XCTAssertEqual(controller.textView.backgroundColor, ShinTheme.shinphonyDark.terminal.background.uiColor)
        XCTAssertFalse(controller.loadOlderButton.isHidden)
        var loads = 0
        controller.onLoadOlder = { loads += 1 }
        controller.loadOlderButton.tapForTesting()
        XCTAssertEqual(loads, 1)
        XCTAssertGreaterThanOrEqual(controller.loadOlderButton.bounds.height, 44)
    }

    func testLoadOlderHiddenWhenNothingOlder() {
        let controller = make(state(hasMore: false))
        host(controller)
        XCTAssertTrue(controller.loadOlderButton.isHidden)
    }

    func testLoadOlderDisabledWhileFetching() {
        let controller = make(state(isFetching: true))
        host(controller)
        XCTAssertFalse(controller.loadOlderButton.isEnabled)
    }

    func testBackToLivePillCarriesDotOnlyWithNewOutput() {
        let controller = make(state(newOutput: false))
        host(controller)
        XCTAssertTrue(controller.newOutputDot.isHidden)
        XCTAssertEqual(controller.backToLiveButton.accessibilityLabel, "Back to live")
        controller.apply(state(newOutput: true))
        PageFixtures.settle(controller.view)
        XCTAssertFalse(controller.newOutputDot.isHidden)
        XCTAssertEqual(controller.backToLiveButton.accessibilityLabel, "Back to live, new output")
        var live = 0
        controller.onBackToLive = { live += 1 }
        controller.backToLiveButton.tapForTesting()
        XCTAssertEqual(live, 1)
        XCTAssertGreaterThanOrEqual(controller.backToLiveButton.bounds.height, 44)
    }

    func testOlderPrependKeepsReadingPosition() {
        let controller = make(state(text: (0 ..< 200).map { "row \($0)" }.joined(separator: "\n")))
        host(controller)
        controller.textView.setContentOffset(CGPoint(x: 0, y: 40), animated: false)
        let before = controller.textView.contentSize.height
        controller.apply(state(text: (0 ..< 400).map { "old \($0)" }.joined(separator: "\n") + "\n"
            + (0 ..< 200).map { "row \($0)" }.joined(separator: "\n")))
        controller.view.layoutIfNeeded()
        let grew = controller.textView.contentSize.height - before
        XCTAssertGreaterThan(grew, 0)
        XCTAssertEqual(controller.textView.contentOffset.y, 40 + grew, accuracy: 2, "the reader's row stays put")
    }

    func testPageForwardsTerminalTopToOnLoadOlderHistory() throws {
        let page = try PageFixtures.page(theme: .shinphonyDark, terminalTheme: .builtIn(.shinphonyDark))
        XCTAssertNil(page.terminalView.onReachedHistoryTop, "no host: no callback")
        var asked = 0
        page.onLoadOlderHistory = { asked += 1 }
        page.terminalView.onReachedHistoryTop?()
        XCTAssertEqual(asked, 1)
        page.onLoadOlderHistory = nil
        XCTAssertNil(page.terminalView.onReachedHistoryTop)
    }

    func testNoAX3OrAX5Violations() {
        for newOutput in [false, true] {
            let reports = AccessibilityAudit.matrix("hc-history-\(newOutput)") {
                self.make(self.state(newOutput: newOutput))
            }
            for report in reports where !report.isClean { XCTFail(report.detail()) }
        }
    }
}
#endif
