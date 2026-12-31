import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

/// NR-99 round 2 (B5): on the simulator the passphrase keyboard covered "Import key", so the tap never landed and
/// the sheet sat there. The return key now imports, and the button rides on the keyboard.
@MainActor
final class KeyImportKeyboardUIKitTests: XCTestCase {
    private func views(in root: UIView, identifier: String) -> [UIView] {
        (root.accessibilityIdentifier == identifier ? [root] : []) + root.subviews.flatMap { views(in: $0, identifier: identifier) }
    }

    private func page(
        size: CGSize = HostRender.Device.iPhone.size, saved: @escaping (ImportedKey) -> Void
    ) throws -> (KeyImportViewController, UITextField) {
        let inspector: PrivateKeyInspector = { _, _ in
            InspectedPrivateKey(algorithm: "ssh-ed25519", publicKeyBlob: Data(repeating: 7, count: 51), isEncrypted: true)
        }
        let vc = KeyImportViewController(
            theme: .shinphonyDark, model: KeyImportModel(inspector: inspector), onImported: saved, onCancel: {})
        _ = HostRender.host(vc, size: size, theme: .dark)
        let keyInput = try XCTUnwrap(views(in: vc.view, identifier: "key-import-page.key-input").first as? UITextView)
        keyInput.text = "-----BEGIN OPENSSH PRIVATE KEY-----\nabc\n-----END OPENSSH PRIVATE KEY-----"
        vc.keyTextChangedForTesting()
        let passphrase = try XCTUnwrap(
            views(in: vc.view, identifier: "key-import-page.passphrase").compactMap { $0 as? UITextField }.first)
        passphrase.text = "secret"
        return (vc, passphrase)
    }

    func testPassphraseReturnKeyImports() throws {
        var saved: [ImportedKey] = []
        let (vc, passphrase) = try page { saved.append($0) }
        XCTAssertEqual(passphrase.returnKeyType, .go)
        XCTAssertFalse(vc.textFieldShouldReturn(passphrase))
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.passphrase, "secret")
    }

    func testReturnWithoutAKeyOnlyClosesTheKeyboard() throws {
        var saved = 0
        let (vc, passphrase) = try page { _ in saved += 1 }
        let keyInput = try XCTUnwrap(views(in: vc.view, identifier: "key-import-page.key-input").first as? UITextView)
        keyInput.text = ""
        vc.keyTextChangedForTesting()
        XCTAssertFalse(vc.textFieldShouldReturn(passphrase))
        XCTAssertEqual(saved, 0)
    }

    func testImportButtonStaysAboveTheKeyboard() throws {
        let (vc, _) = try page { _ in }
        let button = try XCTUnwrap(views(in: vc.view, identifier: "key-import-page.continue").first)
        let pinned = vc.view.constraints.contains { c in
            c.isActive && (c.firstItem as AnyObject?) === button && c.firstAttribute == .bottom
                && (c.secondItem as AnyObject?) === vc.view.keyboardLayoutGuide && c.secondAttribute == .top
        }
        XCTAssertTrue(pinned, "Import button bottom is pinned to keyboardLayoutGuide.top")
    }
    /// Round 3 (B5 g20): with the key text view's keyboard up, the pinned button covered the passphrase field and the
    /// form did not scroll. The form now scrolls under button + keyboard, and focusing a field brings it into view.
    func testPassphraseIsReachableAboveButtonAndKeyboard() throws {
        // The B5 page is a sheet on a 393x852 iPhone: about 783 pt tall, the keyboard (no predictive bar) 336 pt.
        let (vc, passphrase) = try page(size: CGSize(width: 393, height: 783)) { _ in }
        let scroll = try XCTUnwrap(views(in: vc.view, identifier: "key-import-page.scroll").first as? UIScrollView)
        let button = try XCTUnwrap(views(in: vc.view, identifier: "key-import-page.continue").first)
        let keyboardHeight: CGFloat = 336
        vc.simulateKeyboardForTesting(height: keyboardHeight)
        vc.view.layoutIfNeeded()
        let keyboard = CGRect(x: 0, y: vc.view.bounds.maxY - keyboardHeight, width: vc.view.bounds.width, height: keyboardHeight)
        XCTAssertLessThanOrEqual(button.frame.maxY, keyboard.minY, "button rides on the keyboard")
        // The scroll content is inset by everything under the button's top (button + keyboard).
        XCTAssertLessThanOrEqual(
            scroll.frame.maxY - scroll.adjustedContentInset.bottom, button.frame.minY + 0.5,
            "visible scroll area ends above the button")
        let before = passphrase.convert(passphrase.bounds, to: vc.view)
        XCTAssertTrue(before.intersects(button.frame) || before.intersects(keyboard), "g20: covered before focusing")
        vc.textFieldDidBeginEditing(passphrase)
        vc.view.layoutIfNeeded()
        let field = passphrase.convert(passphrase.bounds, to: vc.view)
        XCTAssertFalse(field.intersects(button.frame), "passphrase \(field) vs button \(button.frame)")
        XCTAssertFalse(field.intersects(keyboard), "passphrase \(field) vs keyboard \(keyboard)")
        XCTAssertGreaterThanOrEqual(field.minY, scroll.frame.minY - 0.5, "passphrase below the scroll top")
    }

    func testKeyReturnMovesOnToThePassphrase() throws {
        let (vc, _) = try page { _ in }
        let keyInput = try XCTUnwrap(views(in: vc.view, identifier: "key-import-page.key-input").first as? UITextView)
        XCTAssertEqual(keyInput.returnKeyType, .next)
        let before = keyInput.text
        let end = NSRange(location: (before ?? "").utf16.count, length: 0)
        XCTAssertFalse(vc.textView(keyInput, shouldChangeTextIn: end, replacementText: "\n"), "Return is Next, not a newline")
        XCTAssertTrue(vc.textView(keyInput, shouldChangeTextIn: end, replacementText: "-----END"), "typing still works")
        XCTAssertTrue(vc.textView(keyInput, shouldChangeTextIn: end, replacementText: "a\nb"), "pasting lines still works")
        XCTAssertEqual(keyInput.text, before)
    }
}
#endif
