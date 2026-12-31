#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import ServerUI

/// R7d (Duo run 4): every ServerUI form keeps the focused field above the keyboard on a short (Duo-height) screen.
@MainActor
final class R7dKeyboardFormsUIKitTests: XCTestCase {
    static let size = CGSize(width: 393, height: 560)
    static let keyboardHeight: CGFloat = 300

    static func textFields(in view: UIView) -> [UITextField] {
        var found: [UITextField] = []
        func walk(_ v: UIView) {
            if let field = v as? UITextField, !(v.superview is UITextField) { found.append(field) }
            v.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    /// Focuses the lowest text field, raises a keyboard over the bottom 300 pt, and checks the field ends above it.
    static func assertLowestFieldStaysAboveTheKeyboard(_ vc: UIViewController, name: String,
                                                       file: StaticString = #filePath, line: UInt = #line) throws {
        HostRender.host(vc, size: size, theme: .light)
        vc.view.layoutIfNeeded()
        let fields = textFields(in: vc.view).filter { !$0.isHidden && $0.window != nil || $0.superview != nil }
        let field = try XCTUnwrap(fields.max { $0.convert($0.bounds, to: vc.view).maxY < $1.convert($1.bounds, to: vc.view).maxY },
                                  "\(name): a text field", file: file, line: line)
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: field)
        let top = size.height - keyboardHeight
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: top, width: size.width, height: keyboardHeight),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
        vc.view.layoutIfNeeded()
        let frame = field.convert(field.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(frame.maxY, top + 0.5, "\(name): focused field ends above the keyboard: \(frame)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(name): and is on screen: \(frame)", file: file, line: line)
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: size.height, width: size.width, height: 0),
                       UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0)])
    }

    func testPasswordPageKeepsTheFieldAboveTheKeyboard() throws {
        let vc = PasswordEntryViewController(theme: .appLight, model: PasswordEntryModel(protectOnly: false),
                                             targetLabel: "192.0.2.10:22", onSubmit: { _, _ in }, onCancel: {})
        try Self.assertLowestFieldStaysAboveTheKeyboard(UINavigationController(rootViewController: vc), name: "password")
    }

    func testKeyboardInteractivePageKeepsTheLastPromptAboveTheKeyboard() throws {
        let vc = KeyboardInteractiveViewController(
            theme: .appLight, targetLabel: "192.0.2.10:22",
            drafts: KeyboardInteractiveDrafts.make([
                (text: "Password: ", echo: false), (text: "Verification code:", echo: true),
                (text: "Second code:", echo: true), (text: "PIN:", echo: false),
            ]),
            onSubmit: { _ in }, onCancel: {})
        try Self.assertLowestFieldStaysAboveTheKeyboard(UINavigationController(rootViewController: vc), name: "keyboard-interactive")
    }

    func testServerEditorStillAvoidsWithTheSharedHelper() throws {
        let vc = ServerEditorViewController(theme: .appLight, original: nil, storedKeys: [], defaultUsername: "",
                                            savedPassword: "", onSave: { _ in }, onCancel: {})
        try Self.assertLowestFieldStaysAboveTheKeyboard(UINavigationController(rootViewController: vc), name: "server editor")
    }
}
#endif
