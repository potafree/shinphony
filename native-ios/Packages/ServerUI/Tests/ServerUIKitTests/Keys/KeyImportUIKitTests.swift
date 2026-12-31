import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class KeyImportUIKitTests: XCTestCase {
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func allViews(in root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews(in: $0) }
    }

    private func inspector() -> PrivateKeyInspector {
        { text, passphrase in
            if text.contains(KeyImportFixtures.rsaPEMEncrypted) {
                guard let passphrase, !passphrase.isEmpty else {
                    return InspectedPrivateKey(algorithm: "ssh-rsa", publicKeyBlob: nil, isEncrypted: true)
                }
                guard passphrase == "test-pass-56a" else { throw PrivateKeyInspectionError.wrongPassphrase }
                return InspectedPrivateKey(
                    algorithm: KeyImportFixtures.rsaPublicLineAlgorithm,
                    publicKeyBlob: Data(base64Encoded: KeyImportFixtures.rsaPublicLineBase64)!,
                    isEncrypted: true)
            }
            if text.contains(KeyImportFixtures.ed25519OpenSSH) {
                return InspectedPrivateKey(
                    algorithm: KeyImportFixtures.ed25519PublicLineAlgorithm,
                    publicKeyBlob: Data(base64Encoded: KeyImportFixtures.ed25519PublicLineBase64)!,
                    isEncrypted: false)
            }
            throw PrivateKeyInspectionError.notAKey
        }
    }

    private func importVC(theme: ShinTheme = .shinphonyDark, onImported: @escaping (ImportedKey) -> Void = { _ in }, onCancel: @escaping () -> Void = {}) -> KeyImportViewController {
        KeyImportViewController(
            theme: theme, model: KeyImportModel(inspector: inspector()),
            onImported: onImported, onCancel: onCancel)
    }

    private func importedKey() -> ImportedKey {
        ImportedKey(
            text: KeyImportFixtures.ed25519OpenSSH, passphrase: nil, algorithm: "ssh-ed25519",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
            publicKeyLine: "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)")
    }

    private func wrongPassphraseVC(theme: ShinTheme, style: HostRender.Theme) -> KeyImportViewController {
        let vc = importVC(theme: theme)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: style)
        let keyInput = findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView
        keyInput?.text = KeyImportFixtures.rsaPEMEncrypted
        vc.keyTextChangedForTesting()
        let passphrase = findView(in: vc.view, identifier: "key-import-page.passphrase") as? ShinTextField
        passphrase?.textField.text = "wrong-passphrase"
        (findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)?.tapForTesting()
        vc.view.layoutIfNeeded()
        return vc
    }

    private func publicKeyVC(theme: ShinTheme = .shinphonyDark, onDone: @escaping () -> Void = {}) -> PublicKeyViewController {
        PublicKeyViewController(theme: theme, details: PublicKeyDetails(imported: importedKey()), onDone: onDone)
    }

    func testImportPagePasteAndImportShowsPublicKeyPageData() throws {
        var imported: [ImportedKey] = []
        let vc = importVC(onImported: { imported.append($0) })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        keyInput.text = KeyImportFixtures.ed25519OpenSSH
        vc.keyTextChangedForTesting()
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)
        XCTAssertTrue(cont.isEnabled)
        XCTAssertGreaterThanOrEqual(keyInput.bounds.height, 44)
        cont.tapForTesting()
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(imported.first?.algorithm, "ssh-ed25519")
        XCTAssertEqual(keyInput.text, "")
    }

    func testImportedKeyIsNotInAnyViewTextOrAccessibilityAfterImport() throws {
        let vc = importVC()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        keyInput.text = KeyImportFixtures.ed25519OpenSSH
        let passphrase = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.passphrase") as? ShinTextField)
        passphrase.textField.text = "test-pass-56a"
        vc.keyTextChangedForTesting()
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)
        cont.tapForTesting()
        vc.view.layoutIfNeeded()
        let distinctive = KeyImportFixtures.ed25519OpenSSH.components(separatedBy: "\n")[1]
        for view in allViews(in: vc.view) {
            let texts: [String?] = [
                (view as? UILabel)?.text,
                (view as? UITextField)?.text,
                (view as? UITextView)?.text,
                view.accessibilityLabel,
                view.accessibilityValue,
            ]
            for text in texts {
                XCTAssertFalse(text?.contains(distinctive) ?? false, view.accessibilityIdentifier ?? "no-id")
                XCTAssertFalse(text?.contains("test-pass-56a") ?? false, view.accessibilityIdentifier ?? "no-id")
            }
        }
        XCTAssertEqual(keyInput.accessibilityValue ?? "", "")
        XCTAssertEqual(keyInput.accessibilityLabel, "Private key")
        XCTAssertEqual(keyInput.text, "")
        let placeholder = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-placeholder") as? UILabel)
        XCTAssertEqual(placeholder.text, "-----BEGIN OPENSSH PRIVATE KEY-----")
        XCTAssertFalse(placeholder.isAccessibilityElement)
        XCTAssertFalse(placeholder.isHidden)
    }

    func testMalformedPasteShowsErrorWithoutImporting() throws {
        var imported = 0
        let vc = importVC(onImported: { _ in imported += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        keyInput.text = "not a key"
        vc.keyTextChangedForTesting()
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)
        cont.tapForTesting()
        XCTAssertEqual(imported, 0)
        let error = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.error") as? UILabel)
        XCTAssertFalse(error.isHidden)
        XCTAssertTrue(error.text?.contains("does not look like") ?? false)
    }

    func testEncryptedKeyFocusesPassphraseWhenNeeded() throws {
        let vc = importVC()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        keyInput.text = KeyImportFixtures.rsaPEMEncrypted
        vc.keyTextChangedForTesting()
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)
        cont.tapForTesting()
        let error = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.error") as? UILabel)
        XCTAssertTrue(error.isHidden)
        let passphraseError = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.passphrase-error") as? UILabel)
        XCTAssertFalse(passphraseError.isHidden)
        XCTAssertTrue(passphraseError.text?.contains("encrypted") ?? false)
        XCTAssertEqual(passphraseError.textColor, vc.theme.error.uiColor)
        let passphrase = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.passphrase") as? ShinTextField)
        passphrase.textField.text = "test-pass-56a"
        cont.tapForTesting()
        XCTAssertTrue(error.isHidden)
        XCTAssertTrue(passphraseError.isHidden)
    }

    func testHideKeyboardButtonHiddenUntilKeyboardIsVisible() throws {
        let vc = importVC()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let hide = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(hide.accessibilityIdentifier, "key-import-page.hide-keyboard")
        XCTAssertEqual(hide.title, "Hide keyboard")
        XCTAssertTrue(hide.isHidden)
        vc.setKeyboardVisibleForTesting(true)
        XCTAssertFalse(hide.isHidden)
        vc.setKeyboardVisibleForTesting(false)
        XCTAssertTrue(hide.isHidden)
    }

    func testKeyPlaceholderShownOnlyWhenEmptyAndNeverSubmitted() throws {
        var imported = 0
        let vc = importVC(onImported: { _ in imported += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let placeholder = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-placeholder") as? UILabel)
        XCTAssertFalse(placeholder.isHidden)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        keyInput.text = KeyImportFixtures.ed25519OpenSSH
        vc.keyTextChangedForTesting()
        XCTAssertTrue(placeholder.isHidden)
        keyInput.text = ""
        vc.keyTextChangedForTesting()
        XCTAssertFalse(placeholder.isHidden)
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue") as? ShinButtonBase)
        XCTAssertFalse(cont.isEnabled)
        cont.tapForTesting()
        XCTAssertEqual(imported, 0)
    }

    func testPublicKeyPageShowsOnlyPublicMaterial() throws {
        var done = 0
        let vc = publicKeyVC(onDone: { done += 1 })
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let algorithm = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.algorithm") as? UILabel)
        XCTAssertEqual(algorithm.text, "ssh-ed25519")
        let fingerprint = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.fingerprint") as? UILabel)
        XCTAssertEqual(fingerprint.text?.replacingOccurrences(of: "\n", with: ""), "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")
        let publicLine = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.public-key") as? UILabel)
        XCTAssertEqual(publicLine.text, "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)")
        for view in allViews(in: vc.view) {
            XCTAssertFalse((view as? UILabel)?.text?.contains("PRIVATE KEY") ?? false)
        }
        let copy = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.copy") as? ShinButtonBase)
        XCTAssertGreaterThanOrEqual(copy.bounds.height, 44)
        copy.tapForTesting()
        XCTAssertEqual(UIPasteboard.general.string, "ssh-ed25519 \(KeyImportFixtures.ed25519PublicLineBase64)")
        let copied = try XCTUnwrap(findView(in: vc.view, identifier: "public-key-page.copied"))
        XCTAssertFalse(copied.isHidden)
        let doneButton = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(doneButton.title, "Done")
        XCTAssertEqual(doneButton.style, .done)
        XCTAssertEqual(doneButton.accessibilityIdentifier, "public-key-page.done")
        vc.doneForTesting()
        XCTAssertEqual(done, 1)
    }

    func testImportPageAtAX3StaysScrollableWithCompleteActions() throws {
        let vc = importVC()
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: CGSize(width: 320, height: 700), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        vc.setKeyboardVisibleForTesting(true)
        XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.accessibilityIdentifier, "key-import-page.cancel")
        let hide = try XCTUnwrap(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(hide.accessibilityIdentifier, "key-import-page.hide-keyboard")
        XCTAssertEqual(hide.title, "Hide keyboard")
        XCTAssertFalse(hide.isHidden)
        let cont = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.continue"))
        XCTAssertGreaterThanOrEqual(cont.bounds.height, 44)
        XCTAssertTrue(vc.view.bounds.contains(cont.frame))
        let chooseFile = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.choose-file"))
        XCTAssertGreaterThanOrEqual(chooseFile.bounds.height, 44)
        let scrollForButton = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.scroll") as? UIScrollView)
        XCTAssertGreaterThan(scrollForButton.contentSize.height, 0)
        let keyInput = try XCTUnwrap(findView(in: vc.view, identifier: "key-import-page.key-input") as? UITextView)
        XCTAssertEqual(keyInput.accessibilityLabel, "Private key")
    }

    func testKeyPagesRenderFourHostImages() throws {
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ theme: ShinTheme, _ style: HostRender.Theme) throws {
            let png = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "keys-\(name)", to: directory)
            }
            written += 1
        }
        try render("import-dark", importVC(), .shinphonyDark, .dark)
        try render("import-light", importVC(theme: .solarizedLight), .solarizedLight, .light)
        try render("public-dark", publicKeyVC(), .shinphonyDark, .dark)
        try render("public-light", publicKeyVC(theme: .solarizedLight), .solarizedLight, .light)
        try render("import-error-dark", wrongPassphraseVC(theme: .shinphonyDark, style: .dark), .shinphonyDark, .dark)
        try render("import-error-light", wrongPassphraseVC(theme: .solarizedLight, style: .light), .solarizedLight, .light)
        XCTAssertEqual(written, 6)
    }
}
#endif
