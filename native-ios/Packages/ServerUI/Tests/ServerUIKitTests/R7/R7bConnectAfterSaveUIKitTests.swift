import Foundation
#if canImport(UIKit)
import HostRender
@testable import ServerUI
import ShinDesign
import ShinKit
import ShinModels
import UIKit
import XCTest

/// R7b (#702, iPad B run2): after Save the system "Save Password?" alert still came up over the trust page, and the
/// Trust tap that followed landed outside the iPad form sheet, which dismissed it as a Reject. The secret is emptied
/// before the editor hands the save on (iOS reads the form when the dismissal starts, before viewWillDisappear), and
/// the trust page cannot be dismissed by a tap outside or a swipe: only Trust or Reject answer it.
@MainActor
final class R7bConnectAfterSaveUIKitTests: XCTestCase {
    private func textField(_ id: String, in root: UIView) -> UITextField? {
        if let field = root as? UITextField, field.accessibilityIdentifier == id { return field }
        for subview in root.subviews { if let found = textField(id, in: subview) { return found } }
        return nil
    }

    private func editor(onSave: @escaping (ServerEditorSave) -> Void) -> (ServerEditorViewController, UITextField) {
        let vc = ServerEditorViewController(
            theme: .appLight, original: nil, storedKeys: [], defaultUsername: "", savedPassword: "",
            onSave: onSave, onCancel: {})
        let nav = UINavigationController(rootViewController: vc)
        _ = HostRender.host(nav, size: CGSize(width: 1024, height: 1366), theme: .light)
        nav.view.layoutIfNeeded()
        for (id, text) in [("server-editor.name", "M3 Host"), ("server-editor.host", "127.0.0.1"),
                           ("server-editor.username", "bench"), ("server-editor.password", "hunter2")] {
            let field = textField(id, in: vc.view)
            field?.text = text
            field?.sendActions(for: .editingChanged)
        }
        return (vc, textField("server-editor.password", in: vc.view)!)
    }

    func testSaveEmptiesTheSecretFieldBeforeHandingTheSaveOn() {
        var fieldTextAtSave: String?
        var saved: ServerEditorSave?
        var password: UITextField?
        let (vc, field) = editor { save in
            saved = save
            fieldTextAtSave = password?.text
        }
        password = field
        vc.saveForTesting()
        XCTAssertEqual(saved?.password, "hunter2", "the typed password is saved")
        XCTAssertEqual(fieldTextAtSave, "", "the field is empty before the sheet starts to leave")
    }

    func testAFailedSaveGivesTheSecretBack() {
        let (vc, field) = editor { _ in }
        vc.saveForTesting()
        vc.showSaveFailure("Could not save the password.")
        XCTAssertEqual(field.text, "hunter2", "the sheet stays and the person does not retype the password")
        vc.saveForTesting()
        XCTAssertEqual(field.text, "", "a second Save empties it again")
    }

    func testTheTrustPageOnlyAnswersThroughItsButtons() {
        let page = HostKeyConfirmationViewController(
            theme: .appLight,
            model: HostKeyConfirmationModel(
                question: HostKeyQuestion(host: "192.0.2.10", port: 22, hop: .target, algorithm: "ssh-ed25519",
                                          fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", change: .firstSeen),
                note: .none),
            onTrust: {}, onReject: {})
        XCTAssertTrue(page.isModalInPresentation, "a tap outside the iPad form sheet must not reject a host key")
    }
}
#endif
