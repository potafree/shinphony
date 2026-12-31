#if canImport(UIKit)
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

/// #906 §2.2: the composer has its own prompt keyboard memory (Chinese there, English in the terminal) and keeps
/// its literal-safe traits.
@MainActor
final class ComposerTextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() {
        let composer = ComposerView(theme: .shinphonyDark)
        XCTAssertTrue((composer.textView as UIView) is UITextView)
        XCTAssertEqual(composer.textView.textInputContextIdentifier, "net.potafree.shinphony.input.prompt")
        XCTAssertEqual(composer.textView.smartQuotesType, .no)
        XCTAssertEqual(composer.textView.smartDashesType, .no)
        XCTAssertEqual(composer.textView.autocorrectionType, .no)
        XCTAssertEqual(composer.textView.keyboardType, .default)
        let quickSend = HerdrQuickSendBarView(theme: .shinphonyDark, glassEnvironment: nil)
        XCTAssertEqual(quickSend.inputField.textField.textInputContextIdentifier, "net.potafree.shinphony.input.prompt")
    }
}
#endif
