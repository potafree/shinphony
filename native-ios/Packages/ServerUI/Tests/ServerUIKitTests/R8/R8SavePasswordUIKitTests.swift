import Foundation
#if canImport(UIKit)
import HostRender
@testable import ServerUI
import ShinDesign
import ShinKit
import ShinModels
import UIKit
import XCTest

/// R8 (#710): the system "Save Password?" offer stayed after Add Computer because the User field next to the secret
/// still looked like a username to iOS. Every user-name field in host credential forms opts out of AutoFill as well.
@MainActor
final class R8SavePasswordUIKitTests: XCTestCase {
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

    private func serverEditor() -> ServerEditorViewController {
        ServerEditorViewController(
            theme: .appLight, original: nil, storedKeys: [], defaultUsername: "", savedPassword: "",
            onSave: { _ in }, onCancel: {})
    }

    private func jumpHostEditor() -> JumpHostEditorViewController {
        JumpHostEditorViewController(
            theme: .appLight, draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "192.0.2.1", username: "alex")),
            onSave: { _ in })
    }

    private func passwordPage() -> PasswordEntryViewController {
        PasswordEntryViewController(
            theme: .appLight, model: PasswordEntryModel(protectOnly: false), targetLabel: "192.0.2.10:22",
            onSubmit: { _, _ in }, onCancel: {})
    }

    private func keyboardInteractivePage() -> KeyboardInteractiveViewController {
        KeyboardInteractiveViewController(
            theme: .appLight, targetLabel: "192.0.2.10:22",
            drafts: KeyboardInteractiveDrafts.make([(text: "Password: ", echo: false), (text: "Code:", echo: true)]),
            onSubmit: { _ in }, onCancel: {})
    }

    private func keyImportPage() -> KeyImportViewController {
        KeyImportViewController(
            theme: .appLight, model: KeyImportModel(inspector: { _, _ in throw PrivateKeyInspectionError.notAKey }),
            onImported: { _ in }, onCancel: {})
    }

    func testUserFieldsAreOutOfPasswordAutoFill() {
        let server = hosted(serverEditor())
        let serverUser = server.first { $0.accessibilityIdentifier == "server-editor.username" }
        XCTAssertNotNil(serverUser, "server-editor.username")
        XCTAssertEqual(serverUser?.textContentType, .oneTimeCode, "server-editor.username must opt out of Password AutoFill")
        XCTAssertEqual(serverUser?.autocapitalizationType, UITextAutocapitalizationType.none, "server-editor.username autocapitalization")
        XCTAssertEqual(serverUser?.autocorrectionType, .no, "server-editor.username autocorrection")

        let jump = hosted(jumpHostEditor())
        let jumpUser = jump.first { $0.accessibilityIdentifier == "jump.username" }
        XCTAssertNotNil(jumpUser, "jump.username")
        XCTAssertEqual(jumpUser?.textContentType, .oneTimeCode, "jump.username must opt out of Password AutoFill")
        XCTAssertEqual(jumpUser?.autocapitalizationType, UITextAutocapitalizationType.none, "jump.username autocapitalization")
        XCTAssertEqual(jumpUser?.autocorrectionType, .no, "jump.username autocorrection")

        let keyboard = hosted(keyboardInteractivePage())
        let prompt = keyboard.first { $0.accessibilityIdentifier == "keyboard-page.field-1" }
        XCTAssertNotNil(prompt, "keyboard-page.field-1")
        XCTAssertEqual(prompt?.textContentType, .oneTimeCode, "non-secret keyboard-interactive prompt must opt out")
        XCTAssertEqual(prompt?.autocapitalizationType, UITextAutocapitalizationType.none, "keyboard-page.field-1 autocapitalization")
        XCTAssertEqual(prompt?.autocorrectionType, .no, "keyboard-page.field-1 autocorrection")
    }

    func testNoCredentialFormClaimsUsernameOrPassword() {
        let pages: [(String, UIViewController)] = [
            ("server editor", serverEditor()),
            ("jump-host editor", jumpHostEditor()),
            ("password page", passwordPage()),
            ("keyboard-interactive page", keyboardInteractivePage()),
            ("key import", keyImportPage()),
        ]
        for (name, vc) in pages {
            let fields = hosted(vc)
            for field in fields {
                let id = field.accessibilityIdentifier ?? "?"
                for claimed in [UITextContentType.username, .password, .newPassword] {
                    XCTAssertNotEqual(field.textContentType, claimed, "\(name): \(id) claims \(claimed.rawValue)")
                }
            }
        }
    }
}
#endif
