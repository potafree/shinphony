import AppShell
import XCTest

final class ShellLayoutTests: XCTestCase {
    func testPhoneUsesNavigationStackAndPadUsesSplitView() {
        XCTAssertEqual(ShellLayout.container(for: .phone), .navigationStack)
        XCTAssertEqual(ShellLayout.container(for: .pad), .splitView)
        XCTAssertEqual(ShellLayout.container(for: .other), .splitView)
    }

    /// #882 (PR 1A): foldable phones (iPhone Duo unfolded 951x669) use `.splitView` while slab phones stay on
    /// `.navigationStack`; `.pad` and `.other` always use `.splitView` regardless of size.
    func testContainerUsesSplitViewOnFoldablePhoneScreenAndNavStackOnSlabPhones() {
        XCTAssertEqual(ShellLayout.container(for: .phone, screenSize: ShellSize(width: 393, height: 852)), .navigationStack)
        XCTAssertEqual(ShellLayout.container(for: .phone, screenSize: ShellSize(width: 440, height: 956)), .navigationStack)
        XCTAssertEqual(ShellLayout.container(for: .phone, screenSize: ShellSize(width: 465, height: 678)), .navigationStack)
        XCTAssertEqual(ShellLayout.container(for: .phone, screenSize: ShellSize(width: 951, height: 669)), .splitView)
        XCTAssertEqual(ShellLayout.container(for: .phone, screenSize: ShellSize(width: 669, height: 951)), .splitView)
        XCTAssertEqual(ShellLayout.container(for: .pad, screenSize: ShellSize(width: 320, height: 600)), .splitView)
        XCTAssertEqual(ShellLayout.container(for: .pad, screenSize: ShellSize(width: 1032, height: 1376)), .splitView)
        XCTAssertEqual(ShellLayout.container(for: .other, screenSize: ShellSize(width: 393, height: 852)), .splitView)
    }

    func testPhoneWindowAlwaysUsesTheStack() {
        XCTAssertTrue(ShellLayout.isCollapsed(container: .navigationStack, horizontalSizeClass: .compact))
        XCTAssertTrue(ShellLayout.isCollapsed(container: .navigationStack, horizontalSizeClass: .regular))
    }

    func testSplitCollapsesAtCompactWidth() {
        XCTAssertTrue(ShellLayout.isCollapsed(container: .splitView, horizontalSizeClass: .compact))
        XCTAssertEqual(ShellLayout.splitBehavior(horizontalSizeClass: .compact), .collapsed)
    }

    func testSplitStaysExpandedAtRegularWidth() {
        XCTAssertFalse(ShellLayout.isCollapsed(container: .splitView, horizontalSizeClass: .regular))
        XCTAssertFalse(ShellLayout.isCollapsed(container: .splitView, horizontalSizeClass: .unspecified))
        XCTAssertEqual(ShellLayout.splitBehavior(horizontalSizeClass: .regular), .sidebarAndContent)
    }

    func testCollapsingKeepsOpenSessionOnTop() {
        XCTAssertEqual(ShellLayout.topColumnWhenCollapsing(contentShowsSession: true), .content)
        XCTAssertEqual(ShellLayout.topColumnWhenCollapsing(contentShowsSession: false), .list)
    }
}
