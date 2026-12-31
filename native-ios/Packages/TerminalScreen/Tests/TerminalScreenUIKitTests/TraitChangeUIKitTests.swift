#if canImport(UIKit)
import HostRender
import ShinDesign
@testable import TerminalScreen
import UIKit
import XCTest

/// R6 (#699, M125): UIKit hands a registerForTraitChanges handler the PREVIOUS traits. A component must report the new
/// size right after one Large → AX3 change, without waiting for another change or a layout pass.
@MainActor
func valuesAcrossOneTraitChange<V: UIView>(_ view: V, width: CGFloat = 360, read: (V) -> CGFloat) -> (large: CGFloat, ax3: CGFloat) {
    let host = UIViewController()
    host.view.addSubview(view)
    view.frame = CGRect(x: 0, y: 0, width: width, height: 120)
    HostRender.host(host, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: .large)
    let large = read(view)
    host.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
    host.updateTraitsIfNeeded()
    view.updateTraitsIfNeeded()
    return (large, read(view))
}

@MainActor
final class TerminalTraitChangeUIKitTests: XCTestCase {
    func testConnectionStatusBarReportsAX3AfterOneTraitChange() {
        let bar = ConnectionStatusBar(theme: .appDark)
        let sizes = valuesAcrossOneTraitChange(bar) { $0.messageLabel.font.pointSize }
        XCTAssertEqual(sizes.large, ShinTypography.font(for: .subheadline, category: .large).pointSize)
        XCTAssertEqual(sizes.ax3, ShinTypography.font(for: .subheadline, category: .accessibilityExtraExtraExtraLarge).pointSize)
    }
}
#endif
