import Foundation
#if canImport(UIKit)
import HostRender
@testable import ServerUI
import ShinDesign
import ShinModels
import UIKit
import XCTest

/// #906 §2.2: endpoints, users and paths share the ASCII keyboard memory; the display name uses the general one.
@MainActor
final class ServerTextInputContextUIKitTests: XCTestCase {
    func testRespondersExposeDistinctPublicTextInputContextIdentifiersAndSafeTraits() {
        let vc = ServerEditorViewController(
            theme: .appDark,
            original: ServerProfile(id: "srv", name: "Example", host: "192.0.2.10", port: 22,
                                    username: "alex", authMethod: .password, colorTag: .blue),
            storedKeys: [], defaultUsername: "alex", savedPassword: "", onSave: { _ in }, onCancel: {})
        vc.loadViewIfNeeded()
        XCTAssertEqual(vc.hostField.textField.textInputContextIdentifier, "net.potafree.shinphony.input.ascii")
        XCTAssertEqual(vc.portField.textField.textInputContextIdentifier, "net.potafree.shinphony.input.ascii")
        XCTAssertEqual(vc.usernameField.textField.textInputContextIdentifier, "net.potafree.shinphony.input.ascii")
        XCTAssertEqual(vc.nameField.textField.textInputContextIdentifier, "net.potafree.shinphony.input.general")
        XCTAssertEqual(vc.hostField.textField.keyboardType, .URL)
        XCTAssertEqual(vc.hostField.textField.autocorrectionType, .no)
        XCTAssertEqual(vc.hostField.textField.smartQuotesType, .no)
    }
}
#endif
