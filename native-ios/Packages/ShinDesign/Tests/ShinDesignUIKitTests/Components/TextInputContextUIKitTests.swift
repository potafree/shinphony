#if canImport(UIKit)
import ShinL10n
import UIKit
import XCTest
@testable import ShinDesign

/// #906 §2.3: fields carry a public `textInputContextIdentifier`, so iOS keeps one keyboard language per role.
@MainActor
final class TextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() {
        let plain = ShinTextField(theme: .appDark, label: "Name")
        XCTAssertNil(plain.inputContext)
        XCTAssertNil(plain.textField.textInputContextIdentifier)

        let host = ShinTextField(theme: .appDark, label: "Address", inputContext: .technicalIdentifier)
        XCTAssertEqual(host.inputContext, .technicalIdentifier)
        XCTAssertEqual(host.textField.textInputContextIdentifier, "net.potafree.shinphony.input.ascii")
        host.inputContext = .searchAndNaming
        XCTAssertEqual(host.textField.inputContext, .searchAndNaming)
        XCTAssertEqual(host.textField.textInputContextIdentifier, "net.potafree.shinphony.input.general")

        let prompt = ShinContextTextView(inputContext: .agentPrompt)
        XCTAssertTrue((prompt as UIView) is UITextView)
        XCTAssertEqual(prompt.textInputContextIdentifier, "net.potafree.shinphony.input.prompt")
        let code = ShinContextTextView(inputContext: .codeEditor)
        XCTAssertEqual(code.textInputContextIdentifier, "net.potafree.shinphony.input.code")
        XCTAssertNil(ShinContextTextView().textInputContextIdentifier)

        let search = ShinContextSearchTextField()
        XCTAssertTrue((search as UIView) is UISearchTextField)
        XCTAssertEqual(search.inputContext, .searchAndNaming)
        XCTAssertEqual(search.textInputContextIdentifier, "net.potafree.shinphony.input.general")

        let ids = [host.textField.textInputContextIdentifier, prompt.textInputContextIdentifier,
                   code.textInputContextIdentifier]
        XCTAssertEqual(Set(ids.compactMap { $0 }).count, 3)
        XCTAssertEqual(ShinTextInputContext.allCases.count, 6)
    }
}
#endif
