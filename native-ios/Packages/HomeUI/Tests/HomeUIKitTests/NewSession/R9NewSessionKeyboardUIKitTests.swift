import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// R9 (#712): the New Session sheet is a form. On iPhone it must open at the large detent and stay large whenever a
/// text field is focused, so Name and Start can never sit under the keyboard (the B1 iPhone run failed with
/// `newSession.name not hittable`: a medium sheet put the field at y=632, below the keyboard).
@MainActor
final class R9NewSessionKeyboardUIKitTests: XCTestCase {
    private static let size = CGSize(width: 402, height: 874)
    private static let keyboardHeight: CGFloat = 336

    private func panel() -> NewSessionViewController {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 1)],
            tmuxSessions: ["main", "work"])
        let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                    nowMillis: { 1_763_250_000_000 })
        let vc = NewSessionViewController(theme: .appDark, model: model, creator: FakeNewSessionCreator(),
                                          computerName: "Mac mini")
        HostRender.host(vc, size: Self.size, theme: .dark)
        vc.configureSheetPresentation()
        vc.view.layoutIfNeeded()
        return vc
    }

    /// The keyboard occupies the bottom 336 pt of a 402x874 screen.
    private static func postKeyboard(top: CGFloat) {
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillShowNotification, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: NSValue(
                    cgRect: CGRect(x: 0, y: top, width: size.width, height: size.height - top)),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
    }

    /// R9 item 1: the form opens at the large detent on iPhone (medium stays available by dragging down).
    func testTheFormOpensAtTheLargeDetentOnIPhone() throws {
        let vc = panel()
        let sheet = try XCTUnwrap(vc.sheetPresentationController, "the panel is a sheet")
        XCTAssertEqual(sheet.detents.map(\.identifier), [.medium, .large])
        XCTAssertEqual(sheet.selectedDetentIdentifier, .large,
                       "a form opens large so Name and Start clear the keyboard")
    }

    /// R9 item 1: focusing a field expands the sheet even if no keyboard-show notification arrives (e.g. a keyboard
    /// that is already up, or a drag down to medium before tapping Name).
    func testFieldFocusAloneExpandsTheSheet() {
        let vc = panel()
        vc.applyKeyboardVisible(false)
        XCTAssertFalse(vc.keyboardVisible)
        XCTAssertEqual(try? XCTUnwrap(vc.sheetPresentationController).selectedDetentIdentifier, .medium,
                       "starts at medium after a drag down")
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: vc.nameField.textField)
        XCTAssertTrue(vc.keyboardVisible, "focus alone expands the sheet")
        XCTAssertEqual(try? XCTUnwrap(vc.sheetPresentationController).selectedDetentIdentifier, .large)
    }

    /// R9 item 1: with the keyboard up on a 402x874 screen the focused Name field and Start are fully above it.
    func testFocusedNameAndStartSitAboveTheKeyboard() throws {
        let vc = panel()
        let keyboardTop = Self.size.height - Self.keyboardHeight
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: vc.nameField.textField)
        Self.postKeyboard(top: keyboardTop)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(try XCTUnwrap(vc.sheetPresentationController).selectedDetentIdentifier, .large,
                       "focusing a field keeps the sheet large")
        let name = vc.nameField.convert(vc.nameField.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(name.maxY, keyboardTop + 0.5, "Name above the keyboard: \(name)")
        XCTAssertLessThanOrEqual(vc.startButton.frame.maxY, keyboardTop + 0.5,
                                 "Start above the keyboard: \(vc.startButton.frame)")
    }
}
#endif
