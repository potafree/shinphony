#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

/// #960 (IMG_3994): a system `<` bar floated above the terminal page's own top bar. An interactive pop that starts
/// shows the bar for the page below (`willShow`); when it is cancelled the terminal page stays, and the bar must hide
/// again (`didShow` reasserts it for the page that is shown).
@MainActor
final class ShellBarAfterCancelledPopTests: XCTestCase {
    func testBarHidesAgainWhenTheOwnTopBarPageStaysShown() throws {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let page = UIViewController()
        root.showPage(page, drawsOwnTopBar: true, animated: false)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let navigation = root.listNavigationController
        XCTAssertTrue(navigation.topViewController === page)
        XCTAssertTrue(navigation.isNavigationBarHidden)

        // The swipe begins: UIKit announces the list below and the bar shows.
        let below = try XCTUnwrap(navigation.viewControllers.first)
        navigation.navigationController(navigation, willShow: below, animated: true)
        XCTAssertFalse(navigation.isNavigationBarHidden)
        // The swipe is cancelled: the page stays on top, so its own top bar is the only one.
        navigation.navigationController(navigation, didShow: page, animated: true)
        XCTAssertTrue(navigation.isNavigationBarHidden, "no system bar over a page that draws its own top bar")
    }

    func testBarStaysForAPageWithoutItsOwnTopBar() {
        let root = ShellFixtures.root(.navigationStack)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let navigation = root.listNavigationController
        navigation.navigationController(navigation, didShow: root.listController, animated: false)
        XCTAssertFalse(navigation.isNavigationBarHidden)
    }
}
#endif
