#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

/// R7d (Duo run 4): the pairing confirm page (four fields) and the paste page keep the focused field above the
/// keyboard on a short screen.
@MainActor
final class R7dPairingKeyboardUIKitTests: XCTestCase {
    static let size = CGSize(width: 393, height: 560)
    static let keyboardHeight: CGFloat = 300

    static func postKeyboard(top: CGFloat) {
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: top, width: size.width, height: size.height - top),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
    }

    /// Focuses `field`, raises a keyboard over the bottom 300 pt, and checks the field ends above it.
    static func assertStaysAboveTheKeyboard(_ field: UITextField, in root: UIView, name: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: field)
        let top = size.height - keyboardHeight
        postKeyboard(top: top)
        root.layoutIfNeeded()
        let frame = field.convert(field.bounds, to: root)
        XCTAssertLessThanOrEqual(frame.maxY, top + 0.5, "\(name): focused field ends above the keyboard: \(frame)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(frame.minY, 0, "\(name): and is on screen: \(frame)", file: file, line: line)
        postKeyboard(top: size.height)
    }

    func testConfirmPageKeepsTheUserFieldAboveTheKeyboard() throws {
        let vc = PairingConfirmViewController(theme: .appLight, model: PairingFlowModel(), candidate: PairingCandidate(
            name: "Studio", username: "yuki", address: "studio.local", port: 22,
            pins: ["SHA256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"], sasCode: "749286"),
                                              onConfirm: { _ in }, onSaveLater: {})
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: Self.size, theme: .light)
        vc.view.layoutIfNeeded()
        Self.assertStaysAboveTheKeyboard(vc.userField.textField, in: vc.view, name: "confirm User")
        Self.assertStaysAboveTheKeyboard(vc.portField.textField, in: vc.view, name: "confirm Port")
    }
}
#endif
