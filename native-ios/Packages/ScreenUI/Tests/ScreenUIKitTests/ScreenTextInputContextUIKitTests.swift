#if canImport(UIKit)
import UIKit
import XCTest
@testable import ScreenUI

/// #906 §2.2: the remote screen keyboard bridge has its own keyboard memory, separate from the terminal and the
/// composer, and never restricts the keyboard to ASCII (the remote desktop may run its own IME).
@MainActor
final class ScreenTextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() {
        let bridge = ScreenKeyboardBridgeView(frame: .zero)
        XCTAssertEqual(bridge.textInputContextIdentifier, "net.potafree.shinphony.input.remote-screen")
        XCTAssertEqual(bridge.keyboardType, .default)
        XCTAssertNotEqual(bridge.keyboardType, .asciiCapable)
        XCTAssertEqual(bridge.smartQuotesType, .no)
        XCTAssertEqual(bridge.smartDashesType, .no)
        XCTAssertEqual(bridge.autocorrectionType, .no)
    }
}
#endif
