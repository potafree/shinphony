#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

/// Issue #895 (Line B — TerminalScreen/Composer): RED-first regression tests for
/// - P0-2: CommandOutputSetupViewController scroll & ComposerAttachmentPreviewViewController header/shareButton
///         respecting view.safeAreaLayoutGuide horizontally on Duo (68pt right rail).
@MainActor
final class AtlasFixBComposerUIKitTests: XCTestCase {
    private func pinnedToSafeArea(
        _ item: AnyObject,
        _ attr: NSLayoutConstraint.Attribute,
        in controller: UIViewController
    ) -> Bool {
        let guide = controller.view.safeAreaLayoutGuide
        return controller.view.constraints.contains { c in
            let a = (c.firstItem === item && c.firstAttribute == attr && c.secondItem === guide && c.secondAttribute == attr)
            let b = (c.secondItem === item && c.secondAttribute == attr && c.firstItem === guide && c.firstAttribute == attr)
            return a || b
        }
    }

    func testCommandOutputSetupPinsScrollToSafeAreaOnDuo() throws {
        let vc = CommandOutputSetupViewController(theme: .appDark) { _ in }
        HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        let scroll = try XCTUnwrap(
            vc.view.subviews.first { $0 is UIScrollView } as? UIScrollView,
            "CommandOutputSetupViewController root scroll view"
        )
        XCTAssertTrue(
            pinnedToSafeArea(scroll, .leading, in: vc),
            "CommandOutputSetup scroll leading must pin to view.safeAreaLayoutGuide"
        )
        XCTAssertTrue(
            pinnedToSafeArea(scroll, .trailing, in: vc),
            "CommandOutputSetup scroll trailing must pin to view.safeAreaLayoutGuide so body text clears Duo 9:41 / Done rail"
        )
    }

    func testComposerAttachmentPreviewHeaderClearsDuoRightRail() {
        let image = ComposerAttachmentTrayUIKitTests.solidImage(color: .systemBlue, size: CGSize(width: 320, height: 200))
        let vc = ComposerAttachmentPreviewViewController(theme: .appDark, image: image, displayName: "card-padding.png")
        HostRender.host(vc, size: CGSize(width: 466, height: 678), theme: .dark)
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()

        XCTAssertTrue(
            pinnedToSafeArea(vc.closeButton, .leading, in: vc),
            "closeButton leading must pin to view.safeAreaLayoutGuide"
        )
        XCTAssertTrue(
            pinnedToSafeArea(vc.shareButton, .trailing, in: vc),
            "shareButton trailing must pin to view.safeAreaLayoutGuide so Share icon clears Duo 9:41 right rail"
        )
        XCTAssertTrue(
            pinnedToSafeArea(vc.imageView, .leading, in: vc),
            "imageView leading must pin to view.safeAreaLayoutGuide"
        )
        XCTAssertTrue(
            pinnedToSafeArea(vc.imageView, .trailing, in: vc),
            "imageView trailing must pin to view.safeAreaLayoutGuide"
        )
    }
}
#endif
