#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// PR-2 (#809): while a session connects, the status line names the computer, turns the dot into a spinner and
/// offers a Cancel hit target; once connected the line collapses.
@MainActor
final class ConnectionStatusBarTests: XCTestCase {
    func testConnectingBannerShowsActivitySpinnerHostNameAndCancelAction() throws {
        let page = PageFixtures.host(
            try PageFixtures.page(session: PageFixtures.session(.connecting)), device: .iPhone)
        let peer = SessionPeer(host: "Mac mini", port: 22, isLocal: true, device: "iPhone")
        page.apply(peer: peer)
        PageFixtures.settle(page.view)

        let bar = page.statusBar
        XCTAssertFalse(bar.isHidden)
        XCTAssertEqual(bar.messageLabel.text, "Connecting to Mac mini…")
        XCTAssertTrue(bar.spinner.isAnimating)
        XCTAssertFalse(bar.spinner.isHidden)
        XCTAssertTrue(bar.dot.isHidden)
        XCTAssertTrue(bar.retryButton.isHidden, "Cancel replaces Retry while the connect runs")
        XCTAssertEqual(bar.cancelButton.configuration?.title, "Cancel")
        XCTAssertFalse(bar.cancelButton.isHidden)
        let cancel = PageFixtures.frame(of: bar.cancelButton, in: page)
        XCTAssertGreaterThanOrEqual(cancel.width, 44, "the Cancel hit target is at least 44×44 pt")
        XCTAssertGreaterThanOrEqual(cancel.height, 44)

        var cancelled = 0
        bar.onCancel = { cancelled += 1 }
        bar.cancelButton.tapForTesting()
        XCTAssertEqual(cancelled, 1)

        page.apply(session: PageFixtures.session(.connected))
        XCTAssertTrue(bar.isHidden)
        XCTAssertFalse(bar.spinner.isAnimating)
    }

    func testTheProgressMessageFallsBackWhenNoComputerIsKnown() {
        let session = OpenSession(id: "s", serverID: "m", title: "t", status: .connecting)
        XCTAssertEqual(ConnectionBanner.make(for: session)?.message, "Connecting…")
        XCTAssertEqual(
            ConnectionBanner.make(for: session, peer: SessionPeer(host: "  ", port: 22, isLocal: true, device: "iPhone"))?.message,
            "Connecting…")
    }
}
#endif
