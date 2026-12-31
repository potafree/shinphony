#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ShellRestorationUIKitTests: XCTestCase {
    func testRestoredSceneReopensTheSelectedEntry() {
        let state = ShellRestorationState(selectedEntry: ShellFixtures.entryID, showsContent: true)
        let root = ShellFixtures.root(.navigationStack)
        root.restore(state)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        XCTAssertEqual(root.listNavigationController.viewControllers.count, 2)
        XCTAssertEqual(root.listNavigationController.topViewController?.title, "Connect")
        XCTAssertEqual(root.restorationState, state)
    }

    func testUnknownEntryRestoresTheList() {
        let root = ShellFixtures.root(.splitView)
        root.restore(ShellRestorationState(selectedEntry: "gone", showsContent: true))
        HostRender.host(root, size: HostRender.Device.iPad.size)
        XCTAssertEqual(root.restorationState, .initial)
        XCTAssertTrue(root.contentNavigationController.viewControllers.first === root.contentRoot)
    }

    func testActivityCarriesTheState() throws {
        let state = ShellRestorationState(selectedEntry: ShellFixtures.entryID, showsContent: true)
        let activity = state.userActivity()
        XCTAssertEqual(activity.activityType, ShellRestorationState.activityType)
        XCTAssertEqual(ShellRestorationState(activity: activity), state)
        XCTAssertEqual(ShellRestorationState(activity: nil), .initial)
    }
}
#endif
