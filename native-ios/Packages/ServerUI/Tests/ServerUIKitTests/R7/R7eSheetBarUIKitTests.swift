#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import ServerUI

/// R7e (Duo run 5): the Add Computer sheet lost its bar (Cancel / Add Computer / Save) while the form was scrolled
/// to Password with the keyboard up, so Save was gone. The bar of a sheet form stays pinned: keyboard avoidance only
/// touches the scroll view's insets and offset, and the form puts its bar back if anything hides it.
@MainActor
final class R7eSheetBarUIKitTests: XCTestCase {
    /// The Duo sheet in run 5: 450 x 670 inside a 466 x 678 window.
    static let size = CGSize(width: 450, height: 670)
    static let keyboardHeight: CGFloat = 300

    static func view(_ id: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == id { return root }
        for sub in root.subviews { if let found = view(id, in: sub) { return found } }
        return nil
    }

    static func postKeyboard(top: CGFloat) {
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: top, width: size.width, height: size.height - top),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
    }

    static func editor() -> (UINavigationController, ServerEditorViewController) {
        let vc = ServerEditorViewController(theme: .appLight, original: nil, storedKeys: [], defaultUsername: "",
                                            savedPassword: "", onSave: { _ in }, onCancel: {})
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: size, theme: .light)
        nav.view.layoutIfNeeded()
        return (nav, vc)
    }

    static func assertBarPinned(_ nav: UINavigationController, frame: CGRect, _ what: String,
                                file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(nav.isNavigationBarHidden, "\(what): bar shown", file: file, line: line)
        XCTAssertFalse(nav.navigationBar.isHidden, "\(what): bar view shown", file: file, line: line)
        XCTAssertEqual(nav.view.frame, frame, "\(what): sheet frame unchanged", file: file, line: line)
        XCTAssertTrue(nav.view.transform.isIdentity, "\(what): sheet not transformed", file: file, line: line)
        XCTAssertTrue(nav.topViewController?.view.transform.isIdentity ?? false, "\(what): page not transformed", file: file, line: line)
        let bar = nav.navigationBar.convert(nav.navigationBar.bounds, to: nav.view)
        XCTAssertTrue(nav.view.bounds.contains(bar), "\(what): bar \(bar) inside the sheet \(nav.view.bounds)", file: file, line: line)
        XCTAssertEqual(nav.topViewController?.navigationItem.rightBarButtonItem?.accessibilityIdentifier,
                       "server-editor.save", file: file, line: line)
        if let save = view("server-editor.save", in: nav.navigationBar) {
            let rect = save.convert(save.bounds, to: nav.view)
            XCTAssertTrue(nav.view.bounds.contains(rect), "\(what): Save \(rect) inside the sheet", file: file, line: line)
        }
    }

    /// Astra's criterion: with Password focused and the keyboard up, the sheet and its bar stay put.
    func testPasswordFocusedWithTheKeyboardKeepsTheBarAndSave() throws {
        let (nav, vc) = Self.editor()
        let frame = nav.view.frame
        // The Password row is below the fold on this screen; bring its cell in (as a drag or Return would).
        var container = Self.view("server-editor.password", in: vc.view)
        if let table = Self.view("server-editor.table", in: vc.view) as? UITableView {
            var y: CGFloat = 0
            while container == nil, y < table.contentSize.height {
                y += 120
                table.contentOffset.y = y
                nav.view.layoutIfNeeded()
                container = Self.view("server-editor.password", in: vc.view)
            }
        }
        let password = try XCTUnwrap((container as? ShinTextField)?.textField ?? container as? UITextField, "Password field")
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: password)
        Self.postKeyboard(top: Self.size.height - Self.keyboardHeight)
        nav.view.layoutIfNeeded()
        let field = password.convert(password.bounds, to: nav.view)
        XCTAssertLessThanOrEqual(field.maxY, Self.size.height - Self.keyboardHeight + 0.5, "Password above the keyboard: \(field)")
        Self.assertBarPinned(nav, frame: frame, "password + keyboard")
        Self.postKeyboard(top: Self.size.height)
        nav.view.layoutIfNeeded()
        Self.assertBarPinned(nav, frame: frame, "keyboard down")
    }

    /// The run-5 recording: the bar vanished as the form was dragged (system bar hiding, not our frame). The editor
    /// opts out of every bar-hiding behaviour and puts a hidden bar back on its next layout.
    func testTheEditorPutsAHiddenBarBack() throws {
        let (nav, vc) = Self.editor()
        let frame = nav.view.frame
        XCTAssertFalse(nav.hidesBarsOnSwipe)
        XCTAssertFalse(nav.hidesBarsWhenKeyboardAppears)
        XCTAssertFalse(nav.hidesBarsWhenVerticallyCompact)
        nav.setNavigationBarHidden(true, animated: false)
        vc.view.setNeedsLayout()
        nav.view.layoutIfNeeded()
        Self.assertBarPinned(nav, frame: frame, "after a system hide")
    }

    /// The same for the jump-host editor and the password page, which also end in bar buttons.
    func testOtherSheetFormsPutAHiddenBarBack() throws {
        let password = PasswordEntryViewController(theme: .appLight, model: PasswordEntryModel(protectOnly: false),
                                                   targetLabel: "192.0.2.10:22", onSubmit: { _, _ in }, onCancel: {})
        let jump = JumpHostEditorViewController(
            theme: .appLight, draft: JumpHostDraft(jump: SshJumpHost(name: "Bastion", host: "192.0.2.1", username: "alex")),
            onSave: { _ in })
        for vc: UIViewController in [password, jump] {
            let nav = UINavigationController(rootViewController: vc)
            HostRender.host(nav, size: Self.size, theme: .light)
            nav.view.layoutIfNeeded()
            nav.setNavigationBarHidden(true, animated: false)
            vc.view.setNeedsLayout()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(nav.isNavigationBarHidden, "\(type(of: vc)): bar back")
        }
    }
}
#endif
