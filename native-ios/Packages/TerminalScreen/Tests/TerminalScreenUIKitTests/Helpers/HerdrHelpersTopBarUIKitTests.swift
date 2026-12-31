#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// #913 PR 2 criterion 1 (spec §1.1, §1.3): the helpers pill costs 0 pt where it does not apply, and where it shows
/// on a 393 pt iPhone or the 455.5 pt Duo right pane it never squeezes the #909 tool pill or the icon buttons.
@MainActor
final class HerdrHelpersTopBarUIKitTests: XCTestCase {
    private var retained: [UIViewController] = []

    private func hostedPage(session: OpenSession, width: CGFloat, regular: Bool = false) throws -> TerminalPageViewController {
        let page = try PageFixtures.page(theme: .appDark, session: session, tools: HelpersBarTools())
        page.apply(header: HerdrHelpersFixtures.longHeader)
        HostRender.host(page, size: CGSize(width: width, height: 669), theme: .dark)
        if regular {
            page.traitOverrides.horizontalSizeClass = .regular
            page.updateTraitsIfNeeded()
        }
        PageFixtures.settle(page.view)
        retained.append(page)
        return page
    }

    private func settle(_ page: TerminalPageViewController) {
        page.view.setNeedsLayout()
        PageFixtures.settle(page.view)
    }

    private func hasInspectCommand(_ page: TerminalPageViewController) -> Bool {
        (page.keyCommands ?? []).contains { $0.input == "h" && $0.modifierFlags == [.command, .shift] }
    }

    func testZeroNoiseOnNonHcAndZeroHelpersAndNoPillCompressionOn393iPhoneAnd455Duo() throws {
        // 1. Plain SSH, tmux and Rex: hidden, 0 pt, no menu entry and no ⌘⇧H, even when told there are helpers.
        for manager in [nil, RemoteSessionManager.tmux, .rex] as [RemoteSessionManager?] {
            let page = try hostedPage(session: HerdrHelpersFixtures.session(manager: manager), width: 393)
            page.setHelpers(HerdrHelpersFixtures.badge4())
            settle(page)
            let name = manager?.rawValue ?? "ssh"
            XCTAssertTrue(page.topBar.helpersButton.isHidden, "\(name): pill hidden")
            XCTAssertEqual(page.topBar.helpersButton.frame.width, 0, "\(name): 0 pt in the stack")
            XCTAssertFalse(HerdrHelpersFixtures.menuTitles(page.topBar.moreButton.menu).contains { $0.hasPrefix("Helpers") },
                           "\(name): ⋯ omits Helpers")
            XCTAssertFalse(hasInspectCommand(page), "\(name): no ⌘⇧H")
            XCTAssertNil(page.topBar.helpersMode, "\(name)")
        }

        // 2. An hc terminal with no helpers: still 0 pt, but ⋯ → Helpers and ⌘⇧H are offered.
        let quiet = try hostedPage(session: HerdrHelpersFixtures.session(manager: .hc), width: 393)
        let titleBefore = quiet.topBar.titleButton.bounds.width
        quiet.setHelpers(.none)
        settle(quiet)
        XCTAssertTrue(quiet.topBar.helpersButton.isHidden)
        XCTAssertEqual(quiet.topBar.helpersButton.frame.width, 0)
        XCTAssertEqual(quiet.topBar.titleButton.bounds.width, titleBefore, accuracy: 0.5, "0 helpers: title unchanged")
        XCTAssertEqual(quiet.topBar.style, .menu)
        XCTAssertTrue(HerdrHelpersFixtures.menuTitles(quiet.topBar.moreButton.menu).contains("Helpers"))
        XCTAssertTrue(hasInspectCommand(quiet), "⌘⇧H on hc")
        // Only older finished helpers (OD-1): the pill stays hidden, the menu names them.
        quiet.setHelpers(.parent(subtree: HerdrHelperSubtree(
            rootAddress: "t2sh", visible: [], olderFinished: HerdrHelpersFixtures.subtree.olderFinished)))
        settle(quiet)
        XCTAssertTrue(quiet.topBar.helpersButton.isHidden)
        XCTAssertTrue(HerdrHelpersFixtures.menuTitles(quiet.topBar.moreButton.menu).contains("Helpers (2 finished)"))

        // 3. Visible pill with a 45-char title: iPhone 393 (compact) and the Duo right pane 455.5 (regular).
        for (name, width, regular, minTitle) in [("iphone-393", 393.0, false, 160.0), ("duo-455.5", 455.5, true, 220.0)] {
            let page = try hostedPage(session: HerdrHelpersFixtures.session(manager: .hc), width: width, regular: regular)
            page.setHelpers(.parent(subtree: HerdrHelpersFixtures.subtree))
            settle(page)
            let bar = page.topBar
            let pill = try XCTUnwrap(bar.toolPill, name)
            XCTAssertEqual(HerdrHelpersFixtures.longHeader.title.count, 46, "the #909 long title")
            XCTAssertFalse(bar.helpersButton.isHidden, name)
            XCTAssertEqual(bar.style, .menu, "\(name): a leading accessory below 490 pt keeps the menu pill")
            XCTAssertGreaterThanOrEqual(bar.helpersButton.bounds.width, 48, "\(name): helpers pill squeezed")
            XCTAssertGreaterThanOrEqual(bar.helpersButton.bounds.height, 44, "\(name): 44 pt hit height")
            XCTAssertGreaterThan(pill.bounds.width, 50, "\(name): #909 tool pill crushed")
            XCTAssertGreaterThanOrEqual(pill.bounds.width, bar.toolMenuButton.intrinsicContentSize.width - 0.5, name)
            XCTAssertGreaterThanOrEqual(bar.backButton.bounds.width, 44, name)
            XCTAssertGreaterThanOrEqual(bar.moreButton.bounds.width, 44, name)
            XCTAssertGreaterThanOrEqual(bar.titleButton.bounds.width, minTitle, "\(name): title room (back \(bar.backButton.frame.width), helpers \(bar.helpersButton.frame.width), pill \(pill.frame.width), more \(bar.moreButton.frame.width), bar \(bar.bounds.width), stack \(bar.titleButton.superview?.bounds.width ?? 0))")
            XCTContext.runActivity(named: "measured \(name): title \(bar.titleButton.bounds.width) helpers "
                                   + "\(bar.helpersButton.bounds.width) toolPill \(pill.bounds.width)") { _ in }
            let row: [UIView] = [bar.backButton, bar.titleButton, bar.helpersButton, pill, bar.moreButton]
            let frames = row.map { $0.convert($0.bounds, to: bar) }
            for index in 1..<frames.count {
                XCTAssertLessThanOrEqual(frames[index - 1].maxX, frames[index].minX + 0.5,
                                         "\(name): \(index - 1) overlaps \(index)")
            }
            XCTAssertGreaterThanOrEqual(frames[0].minX, -0.5, name)
            XCTAssertLessThanOrEqual(frames[frames.count - 1].maxX, bar.bounds.maxX + 0.5, name)
            XCTAssertEqual(bar.helpersButton.accessibilityIdentifier, "terminal-helpers-pill")
            XCTAssertEqual(bar.helpersButton.accessibilityLabel, "Helpers")
            XCTAssertEqual(bar.helpersButton.accessibilityValue, "6 helpers, 3 working, 1 needs you")
            XCTAssertTrue(HerdrHelpersFixtures.menuTitles(bar.moreButton.menu).contains("Helpers (6)"), name)

            var inspected = 0
            page.onInspectHelpers = { inspected += 1 }
            bar.helpersButton.sendActions(for: .touchUpInside)
            XCTAssertEqual(inspected, 1, "\(name): a tap inspects")
        }

        // 4. In a child helper the same slot is the [↩ Parent] breadcrumb, capped at 88 pt on a narrow pane.
        let child = try hostedPage(session: HerdrHelpersFixtures.session(manager: .hc, address: "t36k", parent: "t2sh"),
                                   width: 393)
        child.setHelpers(.parentBreadcrumb(parentTitle: "Shinphony / 2", parentAddress: "t2sh", blockedSiblings: 1))
        settle(child)
        let crumb = child.topBar.helpersButton
        XCTAssertFalse(crumb.isHidden)
        XCTAssertLessThanOrEqual(crumb.bounds.width, 88.5)
        XCTAssertGreaterThanOrEqual(crumb.bounds.width, 44)
        XCTAssertEqual(crumb.accessibilityLabel, "Return to parent session, Shinphony / 2")
        XCTAssertEqual(crumb.accessibilityValue, "1 sibling helper needs you")
        XCTAssertGreaterThan(try XCTUnwrap(child.topBar.toolPill).bounds.width, 50)
        var returned = 0
        child.onReturnToParent = { returned += 1 }
        crumb.sendActions(for: .touchUpInside)
        XCTAssertEqual(returned, 1, "1 tap returns")
        XCTAssertTrue((child.keyCommands ?? []).contains {
            $0.input == UIKeyCommand.inputUpArrow && $0.modifierFlags == [.command, .alternate]
        }, "⌘⌥↑ in a child")
        XCTAssertTrue(HerdrHelpersFixtures.menuTitles(child.topBar.moreButton.menu).contains("Sibling Helpers"))
    }
}

@MainActor
final class HelpersBarTools: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController { UIViewController() }
}
#endif
