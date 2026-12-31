#if canImport(UIKit)
@testable import AppShell
import HostRender
import UIKit
import XCTest

@MainActor
final class VisibleTerminalArrivalUIKitTests: XCTestCase {
    func testDeferredTerminalArrivalPublishesOnceAcrossLayoutChurn() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = UIViewController()
        var arrivals = 0
        var hasWindow = false
        root.terminalHasWindow = { _ in hasWindow }
        root.onVisibleTerminalChanged = { if root.isPresentingTerminal(page) { arrivals += 1 } }
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertTrue(root.hasPendingTerminalTransition)
        hasWindow = true
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        for _ in 0..<5 { root.viewDidLayoutSubviews() }
        XCTAssertEqual(arrivals, 1)
        XCTAssertFalse(root.hasPendingTerminalTransition)
    }

    func testSamePageReentryAndCommittedDeparturePublish() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = UIViewController()
        root.terminalHasWindow = { _ in true }
        var visible = [Bool]()
        root.onVisibleTerminalChanged = { visible.append(root.isPresentingTerminal(page)) }
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        root.viewDidLayoutSubviews()
        root.completeReturnToList(from: page, cancelled: false)
        XCTAssertEqual(visible, [true, true, false])
    }
    func testStaleDepartureDoesNotClearReplacementTerminal() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        root.terminalHasWindow = { _ in true }
        let first = UIViewController()
        let second = UIViewController()
        root.showPage(first, drawsOwnTopBar: true, animated: false)
        root.showPage(second, drawsOwnTopBar: true, animated: false)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        root.completeReturnToList(from: first, cancelled: false)
        XCTAssertTrue(root.isPresentingTerminal(second))
        XCTAssertFalse(root.hasPendingTerminalTransition)
    }

    func testCollapsedSplitTerminalArrivalWaitsForWindow() {
        let root = ShellFixtures.root(.splitView)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        var hasWindow = false
        root.terminalHasWindow = { _ in hasWindow }
        let page = UIViewController()
        var arrivals = 0
        root.onVisibleTerminalChanged = { if root.isPresentingTerminal(page) { arrivals += 1 } }
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        XCTAssertTrue(root.hasPendingTerminalTransition)
        hasWindow = true
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        root.viewDidLayoutSubviews()
        XCTAssertEqual(arrivals, 1)
        XCTAssertFalse(root.hasPendingTerminalTransition)
    }

}
#endif
