#if canImport(UIKit)
import AppCore
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
private final class R7cSegmentTools: TerminalToolProvider {
    let tools: [TerminalTool] = [.files, .git]
    func makeContent(for tool: TerminalTool, theme: ShinTheme) -> UIViewController { UIViewController() }
}

/// R7c (iPad run 3, M5): the regular-width tool segments (Terminal | Files | Git) carry stable identifiers, and
/// a finger on a segment reaches it (the pill used to swallow the touch).
@MainActor
final class R7cToolSegmentUIKitTests: XCTestCase {
    func testRegularWidthSegmentsHaveStableIdentifiersAndTakeTheTouch() throws {
        for size in [HostRender.Device.iPad.size, CGSize(width: 1366 - 320, height: 1024)] {
            let page = try PageFixtures.page(theme: .appDark, session: PageFixtures.session(.connected),
                                             tools: R7cSegmentTools(), device: .iPad)
            HostRender.host(page, size: size, theme: .dark)
            PageFixtures.settle(page.view)
            let segment = page.topBar.toolSegment
            XCTAssertNotNil(segment.superview, "\(size): segments shown, not the menu")
            XCTAssertEqual(segment.segmentControls.map { $0.accessibilityIdentifier ?? "" },
                           ["terminal-tool-terminal", "terminal-tool-files", "terminal-tool-git"])
            XCTAssertEqual(segment.segmentControls.map { $0.accessibilityLabel ?? "" }, ["Terminal", "Files", "Git"])
            let files = segment.segmentControls[1]
            var root: UIView = page.view
            while let parent = root.superview { root = parent }
            let center = files.convert(CGPoint(x: files.bounds.midX, y: files.bounds.midY), to: root)
            XCTAssertTrue(root.hitTest(center, with: nil) === files, "\(size): a finger on Files reaches the segment")
            files.tapForTesting()
            XCTAssertEqual(page.selectedTool, .files)
        }
    }
}
#endif
