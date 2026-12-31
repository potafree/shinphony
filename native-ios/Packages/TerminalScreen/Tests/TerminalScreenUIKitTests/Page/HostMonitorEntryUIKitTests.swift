#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// #884 PR 2B (duo-ipad-monitor-layout §3.2): `Host Monitor` is the first item of the ⋯ host section on every
/// workspace, ⌘⇧I opens it, and the presentation is a `.medium` / `.large` sheet on compact width or a 420 × 600
/// up-arrow popover anchored to ⋯ (kept right of a Duo hinge) on regular width. #913 helpers stay untouched.
@MainActor
final class HostMonitorEntryUIKitTests: XCTestCase {
    private typealias F = HerdrHelpersFixtures
    private var retained: [UIViewController] = []

    private func page(manager: RemoteSessionManager?, size: CGSize = CGSize(width: 393, height: 852)) throws
        -> TerminalPageViewController {
        let page = try PageFixtures.page(theme: .appDark, session: F.session(manager: manager), tools: HelpersBarTools())
        HostRender.host(page, size: size, theme: .dark)
        PageFixtures.settle(page.view)
        retained.append(page)
        return page
    }

    private func command(_ page: TerminalPageViewController, _ input: String) -> UIKeyCommand? {
        (page.keyCommands ?? []).first { $0.input == input && $0.modifierFlags == [.command, .shift] }
    }

    private func action(_ title: String, in menu: UIMenu?) -> UIAction? {
        for element in menu?.children ?? [] {
            if let action = element as? UIAction, action.title == title { return action }
            if let sub = element as? UIMenu, let found = action(title, in: sub) { return found }
        }
        return nil
    }

    func testHostMonitorLeadsTheHostSectionSurvivesHelperRefreshAndCmdShiftIOnEveryManager() throws {
        for manager in [nil, RemoteSessionManager.tmux, .rex, .hc] as [RemoteSessionManager?] {
            let name = manager?.rawValue ?? "ssh"
            let page = try page(manager: manager)
            // Nobody listens yet: no item and no ⌘⇧I (0 noise until the app wires it).
            XCTAssertFalse(F.menuTitles(page.topBar.moreButton.menu).contains("Host Monitor"), name)
            XCTAssertNil(command(page, "i"), "\(name): no ⌘⇧I before wiring")

            var opened = 0
            page.onHostMonitor = { opened += 1 }
            page.setHostMenuActions([UIAction(title: "Connection Details") { _ in }])
            var titles = F.menuTitles(page.topBar.moreButton.menu)
            XCTAssertEqual(Array(titles.prefix(2)), ["Host Monitor", "Connection Details"], name)
            let item = try XCTUnwrap(action("Host Monitor", in: page.topBar.moreButton.menu), name)
            XCTAssertEqual(item.accessibilityIdentifier, "terminal-menu-host-monitor")
            XCTAssertEqual(item.image, UIImage(systemName: "gauge.with.dots.needle.33percent"))
            item.performWithSender(nil, target: nil)
            XCTAssertEqual(opened, 1, "\(name): ⋯ → Host Monitor")

            let monitor = try XCTUnwrap(command(page, "i"), "\(name): ⌘⇧I")
            XCTAssertEqual(monitor.title, "Host Monitor")
            let selector = try XCTUnwrap(monitor.action)
            page.perform(selector, with: monitor)
            XCTAssertEqual(opened, 2, "\(name): ⌘⇧I fires")

            // #913: a helpers change rebuilds ⋯; the host section (and the app's items) must survive it.
            page.setHelpers(.parent(subtree: F.subtree))
            titles = F.menuTitles(page.topBar.moreButton.menu)
            XCTAssertEqual(Array(titles.prefix(2)), ["Host Monitor", "Connection Details"], "\(name) after helpers")
            if manager == .hc {
                XCTAssertTrue(titles.contains("Helpers (\(F.subtree.badgeCount))"), "hc: helpers entry kept")
                XCTAssertNotNil(command(page, "h"), "hc: ⌘⇧H kept beside ⌘⇧I")
                XCTAssertFalse(page.topBar.helpersButton.isHidden, "hc: pill shown")
            } else {
                XCTAssertNil(command(page, "h"), "\(name): no ⌘⇧H")
                XCTAssertTrue(page.topBar.helpersButton.isHidden, "\(name): no pill")
            }
            // Clearing the listener drops the item and the chord.
            page.onHostMonitor = nil
            XCTAssertFalse(F.menuTitles(page.topBar.moreButton.menu).contains("Host Monitor"), name)
            XCTAssertNil(command(page, "i"), name)
            XCTAssertTrue(F.menuTitles(page.topBar.moreButton.menu).contains("Connection Details"), name)
        }
    }

    func testHostMonitorPresentsAsMediumSheetOnCompactAndRightOfHingePopoverOnRegular() throws {
        // Compact (iPhone 393): page sheet, .medium + .large, starts at .medium, grabber, scroll expands.
        let phone = try page(manager: nil)
        let phoneMonitor = UIViewController()
        phone.configureHostMonitorPresentation(phoneMonitor, folds: [])
        XCTAssertEqual(phoneMonitor.modalPresentationStyle, .pageSheet)
        let sheet = try XCTUnwrap(phoneMonitor.sheetPresentationController)
        XCTAssertEqual(sheet.detents.map(\.identifier), [.medium, .large])
        XCTAssertEqual(sheet.selectedDetentIdentifier, .medium)
        XCTAssertTrue(sheet.prefersGrabberVisible)
        XCTAssertTrue(sheet.prefersScrollingExpandsWhenScrolledToEdge)

        // Duo unfolded book posture 951 × 669, fold 455.5..495.5, page in the right pane.
        let fold = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        let container = UIViewController()
        let duo = try PageFixtures.page(theme: .appDark, session: F.session(manager: .hc), tools: HelpersBarTools(),
                                        edges: .fixed(top: 0, bottom: 20))
        container.addChild(duo)
        container.view.addSubview(duo.view)
        duo.didMove(toParent: container)
        HostRender.host(container, size: CGSize(width: 951, height: 669), theme: .dark)
        duo.view.frame = CGRect(x: 495.5, y: 0, width: 455.5, height: 669)
        PageFixtures.settle(container.view)
        retained.append(container)
        let monitor = UIViewController()
        duo.configureHostMonitorPresentation(monitor, folds: [fold])
        XCTAssertEqual(monitor.modalPresentationStyle, .popover)
        XCTAssertEqual(monitor.preferredContentSize, CGSize(width: 420, height: 600))
        let popover = try XCTUnwrap(monitor.popoverPresentationController)
        XCTAssertTrue(popover.sourceView === duo.topBar.moreButton, "anchored to ⋯")
        XCTAssertEqual(popover.permittedArrowDirections, .up)
        XCTAssertGreaterThanOrEqual(popover.popoverLayoutMargins.left, fold.maxX + 12, "≥ 12 pt right of the hinge")

        // iPad (no fold): same popover, default margins.
        let pad = try page(manager: .tmux, size: CGSize(width: 1032, height: 1376))
        let padMonitor = UIViewController()
        pad.configureHostMonitorPresentation(padMonitor, folds: [])
        XCTAssertEqual(padMonitor.modalPresentationStyle, .popover)
        XCTAssertEqual(padMonitor.preferredContentSize, CGSize(width: 420, height: 600))
        XCTAssertTrue(padMonitor.popoverPresentationController?.sourceView === pad.topBar.moreButton)
    }
}
#endif
