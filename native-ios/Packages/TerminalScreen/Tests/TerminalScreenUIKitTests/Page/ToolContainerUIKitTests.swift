#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
private final class RecordingToolProvider: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    private(set) var made: [TerminalTool] = []

    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController {
        made.append(tool)
        let content = UIViewController()
        content.view.accessibilityIdentifier = "provided-\(tool.rawValue)"
        return content
    }
}

@MainActor
final class ToolContainerUIKitTests: XCTestCase {
    /// R3a: compact width of 430pt or more shows the tools as icons in the glass pill.
    func testCompactWidthOffersTheToolsAsIconsInTheGlassPill() throws {
        let page = try PageFixtures.page()
        HostRender.host(page, size: CGSize(width: 440, height: 956), theme: .dark)
        PageFixtures.settle(page.view)
        XCTAssertEqual(page.topBar.style, .icons)
        XCTAssertNil(page.topBar.toolMenuButton.superview)
        let segment = page.topBar.toolSegment
        XCTAssertTrue(segment.isDescendant(of: try XCTUnwrap(page.topBar.toolPill)))
        XCTAssertFalse(segment.showsLabels)
        XCTAssertEqual(segment.segmentControls.map { $0.accessibilityLabel }, ["Terminal", "Files", "Git"])
        segment.segmentControls[1].tapForTesting()
        XCTAssertEqual(page.selectedTool, .files)
        XCTAssertTrue(page.terminalView.isHidden)
        XCTAssertTrue(segment.segmentControls[1].itemSelected)
    }

    /// The smallest phone at AX3 folds the pill into one menu button so the title keeps its room.
    func testCompactToolMenuSwitchesToolsWithLargeTextOnTheSmallestPhone() throws {
        let page = try PageFixtures.page()
        let size = CGSize(width: 320, height: 568)
        HostRender.host(page, size: size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        PageFixtures.settle(page.view)
        XCTAssertEqual(page.topBar.style, .menu)
        XCTAssertTrue(page.topBar.toolMenuButton.showsMenuAsPrimaryAction)
        let actions = try XCTUnwrap(page.topBar.toolMenuButton.menu?.children as? [UIAction])
        XCTAssertEqual(actions.map(\.title), ["Terminal", "Files", "Git"])
        XCTAssertEqual(actions.map(\.state), [.on, .off, .off])
        actions[2].performWithSender(nil, target: nil)
        XCTAssertEqual(page.selectedTool, .git)
        XCTAssertEqual(page.topBar.toolMenuButton.accessibilityValue, "Git")
        XCTAssertNotNil(page.view.viewWithIdentifier("terminal-tool-placeholder-git"))
    }

    func testRegularWidthShowsTheToolsAsAnInlineSegmentInTheTopBar() throws {
        let page = PageFixtures.host(try PageFixtures.page(device: .iPad), device: .iPad)
        XCTAssertEqual(page.topBar.style, .labels)
        XCTAssertNil(page.topBar.toolMenuButton.superview)
        let segment = page.topBar.toolSegment
        XCTAssertTrue(segment.isDescendant(of: page.topBar))
        XCTAssertEqual(segment.segmentControls.map { $0.accessibilityLabel }, ["Terminal", "Files", "Git"])
        let top = PageFixtures.frame(of: page.topBar, in: page)
        XCTAssertTrue(top.contains(PageFixtures.frame(of: segment, in: page)))

        segment.segmentControls[2].tapForTesting()
        XCTAssertEqual(page.selectedTool, .git)
        XCTAssertTrue(segment.segmentControls[2].itemSelected)
        XCTAssertNotNil(page.view.viewWithIdentifier("terminal-tool-placeholder-git"))
    }

    func testToolContentComesFromTheProviderAndTerminalComesBackUnchanged() throws {
        let provider = RecordingToolProvider()
        let page = PageFixtures.host(try PageFixtures.page(tools: provider), device: .iPhone)
        XCTAssertEqual(page.topBar.tools, [.terminal, .files, .git])
        let terminalFrame = PageFixtures.frame(of: page.terminalView, in: page)

        page.selectTool(.files)
        PageFixtures.settle(page.view)
        let files = try XCTUnwrap(page.view.viewWithIdentifier("provided-files"))
        // F1 (#751): the key bar leaves with the terminal, and the tool gets its room.
        var toolFrame = terminalFrame
        toolFrame.size.height += PageFixtures.frame(of: page.keyBar, in: page).height
        XCTAssertTrue(page.keyBar.isHidden)
        XCTAssertEqual(PageFixtures.frame(of: files, in: page), toolFrame)
        XCTAssertTrue(page.children.contains(page.toolContent[.files]!))
        XCTAssertTrue(page.terminalView.isHidden)

        page.selectTool(.terminal)
        page.selectTool(.files)
        XCTAssertEqual(provider.made, [.files])
        page.selectTool(.terminal)
        XCTAssertFalse(page.terminalView.isHidden)
        XCTAssertNil(page.view.viewWithIdentifier("provided-files"))
        XCTAssertFalse(page.children.contains(page.toolContent[.files]!))
        XCTAssertEqual(PageFixtures.frame(of: page.terminalView, in: page), terminalFrame)
    }
}

extension UIView {
    func viewWithIdentifier(_ identifier: String) -> UIView? {
        if accessibilityIdentifier == identifier { return self }
        for subview in subviews {
            if let found = subview.viewWithIdentifier(identifier) { return found }
        }
        return nil
    }
}
#endif
