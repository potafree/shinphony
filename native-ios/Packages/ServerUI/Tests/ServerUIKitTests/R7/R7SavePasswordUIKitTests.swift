import Foundation
#if canImport(UIKit)
import HostRender
@testable import ServerUI
import ShinDesign
import ShinKit
import ShinModels
import UIKit
import XCTest

/// R7 (#702): host credentials live in our keychain, never in iCloud Keychain. The system "Save Password?" sheet
/// must not appear after Add Computer: every secret field opts out of Password AutoFill (`.oneTimeCode`), no field
/// claims to be a username or password, and the secrets are cleared before the sheet leaves the window.
@MainActor
final class R7SavePasswordUIKitTests: XCTestCase {
    private func textFields(in root: UIView) -> [UITextField] {
        var found: [UITextField] = []
        if let field = root as? UITextField { found.append(field) }
        for subview in root.subviews { found += textFields(in: subview) }
        return found
    }

    private func hosted(_ vc: UIViewController) -> [UITextField] {
        let nav = UINavigationController(rootViewController: vc)
        _ = HostRender.host(nav, size: CGSize(width: 1024, height: 1366), theme: .light)
        nav.view.layoutIfNeeded()
        for table in allTables(in: vc.view) { table.layoutIfNeeded() }
        return textFields(in: vc.view)
    }

    private func allTables(in root: UIView) -> [UITableView] {
        var found: [UITableView] = (root as? UITableView).map { [$0] } ?? []
        for subview in root.subviews { found += allTables(in: subview) }
        return found
    }

    private func profile() -> ServerProfile {
        ServerProfile(id: "srv-example", name: "Example", host: "192.0.2.10", port: 22, username: "alex", authMethod: .password)
    }

    private func assertOptedOut(_ fields: [UITextField], secrets: Set<String>, file: StaticString = #filePath, line: UInt = #line) {
        let present = Set(fields.compactMap(\.accessibilityIdentifier))
        XCTAssertTrue(secrets.isSubset(of: present), "missing \(secrets.subtracting(present)) in \(present)", file: file, line: line)
        for field in fields {
            let id = field.accessibilityIdentifier ?? "?"
            if secrets.contains(id) {
                XCTAssertEqual(field.textContentType, .oneTimeCode, "\(id) must opt out of Password AutoFill", file: file, line: line)
            }
            for claimed in [UITextContentType.username, .password, .newPassword, .emailAddress] {
                XCTAssertNotEqual(field.textContentType, claimed, "\(id) claims \(claimed.rawValue)", file: file, line: line)
            }
        }
    }

    func testServerEditorSecretsOptOutOfPasswordAutoFill() {
        let vc = ServerEditorViewController(
            theme: .appLight, original: nil, storedKeys: [], defaultUsername: "", savedPassword: "",
            onSave: { _ in }, onCancel: {})
        assertOptedOut(hosted(vc), secrets: ["server-editor.password"])
    }

    func testJumpHostSecretsOptOut() {
        let vc = JumpHostEditorViewController(
            theme: .appLight, draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "192.0.2.1", username: "alex")),
            onSave: { _ in })
        let fields = hosted(vc)
        let secrets = Set(fields.filter(\.isSecureTextEntry).compactMap(\.accessibilityIdentifier))
        XCTAssertFalse(secrets.isEmpty)
        assertOptedOut(fields, secrets: secrets)
    }

    func testPasswordAndKeyboardInteractivePagesOptOut() {
        let password = PasswordEntryViewController(
            theme: .appLight, model: PasswordEntryModel(protectOnly: false), targetLabel: "192.0.2.10:22",
            onSubmit: { _, _ in }, onCancel: {})
        assertOptedOut(hosted(password), secrets: ["password-page.input"])
        let keyboard = KeyboardInteractiveViewController(
            theme: .appLight, targetLabel: "192.0.2.10:22",
            drafts: KeyboardInteractiveDrafts.make([(text: "Password: ", echo: false), (text: "Code:", echo: true)]),
            onSubmit: { _ in }, onCancel: {})
        assertOptedOut(hosted(keyboard), secrets: ["keyboard-page.field-0"])
    }

    func testKeyImportPassphraseOptsOut() {
        let vc = KeyImportViewController(
            theme: .appLight, model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
            onImported: { _ in }, onCancel: {})
        assertOptedOut(hosted(vc), secrets: ["key-import-page.passphrase"])
    }

    func testSecretsAreClearedBeforeTheSheetLeavesTheWindow() {
        let vc = ServerEditorViewController(
            theme: .appLight, original: profile(), storedKeys: [], defaultUsername: "alex", savedPassword: "",
            onSave: { _ in }, onCancel: {})
        let fields = hosted(vc)
        let secret = fields.first { $0.accessibilityIdentifier == "server-editor.password" }
        let user = fields.first { $0.accessibilityIdentifier == "server-editor.username" }
        secret?.text = "hunter2"
        HostCredentialAutoFill.clearSecrets(in: vc.view)
        XCTAssertEqual(secret?.text, "", "the secret is gone before removal, so the save heuristic has nothing to offer")
        XCTAssertEqual(user?.text, "alex", "other fields are left alone")
    }
}
#endif
