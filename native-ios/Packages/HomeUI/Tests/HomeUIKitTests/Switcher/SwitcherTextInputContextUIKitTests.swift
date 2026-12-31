import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// #906 §2.2: session search uses the general keyboard memory, not the terminal's or the composer's.
@MainActor
final class SwitcherTextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() {
        let vc = SessionSwitcherViewController(theme: .appDark, sessions: SwitcherR3bUIKitTests.sessions(), currentID: "fix")
        vc.loadViewIfNeeded()
        XCTAssertTrue((vc.searchField as UIView) is UISearchTextField)
        XCTAssertEqual(vc.searchField.textInputContextIdentifier, "net.potafree.shinphony.input.general")
        XCTAssertEqual(vc.searchField.smartQuotesType, .no)
    }
}
#endif
