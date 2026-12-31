#if canImport(UIKit)
@testable import ShinDesign
import UIKit
import XCTest

/// R7d (Duo run 4): forms on a short screen keep the focused field above the keyboard and can scroll to every field.
@MainActor
final class R7dKeyboardAvoiderTests: XCTestCase {
    private final class LayoutTrackingScrollView: UIScrollView {
        var layoutIfNeededCount = 0
        override func layoutIfNeeded() {
            layoutIfNeededCount += 1
            super.layoutIfNeeded()
        }
    }

    private final class DismissingViewController: UIViewController {
        var dismissing = false
        var movingFromParent = false
        override var isBeingDismissed: Bool { dismissing }
        override var isMovingFromParent: Bool { movingFromParent }
    }

    static func postKeyboard(
        name: Notification.Name = UIResponder.keyboardWillChangeFrameNotification,
        top: CGFloat,
        width: CGFloat,
        height: CGFloat
    ) {
        NotificationCenter.default.post(
            name: name, object: nil,
            userInfo: [
                UIResponder.keyboardFrameEndUserInfoKey: CGRect(x: 0, y: top, width: width, height: height),
                UIResponder.keyboardAnimationDurationUserInfoKey: NSNumber(value: 0),
                UIResponder.keyboardAnimationCurveUserInfoKey: NSNumber(value: UIView.AnimationCurve.easeInOut.rawValue),
            ])
    }

    func testAvoiderSkipsHiddenScrollView() {
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 600))
        let scroll = UIScrollView(frame: root.bounds)
        root.addSubview(scroll)
        let field = UITextField(frame: CGRect(x: 0, y: 500, width: 200, height: 44))
        scroll.addSubview(field)
        let avoider = ShinKeyboardAvoider(scrollView: scroll)

        scroll.isHidden = true
        Self.postKeyboard(top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0)
        scroll.isHidden = false
        root.isHidden = true
        Self.postKeyboard(top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0)
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: field)
        XCTAssertNil(avoider.focused)
    }

    func testAvoiderSkipsScrollViewAfterLeavingWindow() {
        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 600))
        let field = UITextField(frame: CGRect(x: 0, y: 500, width: 200, height: 44))
        scroll.addSubview(field)
        // UIWindow initialization needs an application host on Catalyst; simulate
        // an avoider that has already seen its scroll view attached.
        let avoider = ShinKeyboardAvoider(scrollView: scroll, hasSeenWindow: true)
        XCTAssertNil(scroll.window)

        Self.postKeyboard(top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0)
        XCTAssertEqual(scroll.verticalScrollIndicatorInsets.bottom, 0)
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: field)
        XCTAssertNil(avoider.focused)
    }

    func testFocusedFieldScrollsAboveTheKeyboardAndEveryFieldCanBeReached() throws {
        let theme = ShinTheme.appLight
        let root = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 600))
        let scroll = UIScrollView(frame: root.bounds)
        root.addSubview(scroll)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 16
        stack.frame = CGRect(x: 16, y: 16, width: 361, height: 0)
        let fields = (0 ..< 8).map { ShinTextField(theme: theme, label: "Field \($0)") }
        fields.forEach(stack.addArrangedSubview)
        scroll.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = true
        let fitted = stack.systemLayoutSizeFitting(CGSize(width: 361, height: 0), withHorizontalFittingPriority: .required,
                                                   verticalFittingPriority: .fittingSizeLevel)
        stack.frame.size.height = fitted.height
        scroll.contentSize = CGSize(width: 393, height: fitted.height + 32)
        let avoider = ShinKeyboardAvoider(scrollView: scroll)
        let last = try XCTUnwrap(fields.last)
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: last.textField)
        XCTAssertTrue(avoider.focused === last.textField)
        let keyboardTop: CGFloat = 600 - 300
        Self.postKeyboard(top: keyboardTop, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 300, accuracy: 0.5, "the form can scroll above the keyboard")
        let frame = last.convert(last.bounds, to: root)
        XCTAssertLessThanOrEqual(frame.maxY, keyboardTop - 8 + 0.5, "focused field above the keyboard: \(frame)")
        XCTAssertGreaterThanOrEqual(frame.minY, 0)
        // Moving to another field with the keyboard up scrolls it into view at once.
        NotificationCenter.default.post(name: UITextField.textDidBeginEditingNotification, object: fields[0].textField)
        let first = fields[0].convert(fields[0].bounds, to: root)
        XCTAssertGreaterThanOrEqual(first.minY, -0.5, "\(first)")
        Self.postKeyboard(top: 600, width: 393, height: 0)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5, "inset goes when the keyboard does")
        withExtendedLifetime(avoider) {}
    }

    func testKeyboardWillHideResetsStuckInsetWhenDetachedWithoutLayoutIfNeeded() {
        let scroll = LayoutTrackingScrollView(frame: CGRect(x: 0, y: 0, width: 393, height: 600))
        scroll.contentInset.bottom = 336
        scroll.verticalScrollIndicatorInsets.bottom = 336
        let avoider = ShinKeyboardAvoider(scrollView: scroll, hasSeenWindow: true)
        scroll.layoutIfNeededCount = 0

        Self.postKeyboard(name: UIResponder.keyboardWillHideNotification, top: 600, width: 393, height: 336)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5, "stuck bottom inset must clear on keyboard hide")
        XCTAssertEqual(scroll.verticalScrollIndicatorInsets.bottom, 0, accuracy: 0.5)
        XCTAssertEqual(scroll.layoutIfNeededCount, 0, "must reset inset without laying out a detached scroll view")
        withExtendedLifetime(avoider) {}
    }

    func testKeyboardWillHideResetsStuckInsetWhenCoveredByPushedViewControllerWithoutLayoutIfNeeded() {
        let first = UIViewController()
        first.view.frame = CGRect(x: 0, y: 0, width: 393, height: 600)
        let scroll = LayoutTrackingScrollView(frame: first.view.bounds)
        first.view.addSubview(scroll)
        let nav = UINavigationController(rootViewController: first)
        nav.pushViewController(UIViewController(), animated: false)
        let avoider = ShinKeyboardAvoider(scrollView: scroll)

        // Covered form should ignore keyboard show.
        scroll.layoutIfNeededCount = 0
        Self.postKeyboard(name: UIResponder.keyboardWillShowNotification, top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5, "non-top nav child must not avoid keyboard")
        XCTAssertEqual(scroll.layoutIfNeededCount, 0)

        // If an inset was already applied before pushing, keyboard hide must still clear it without layoutIfNeeded.
        scroll.contentInset.bottom = 336
        scroll.verticalScrollIndicatorInsets.bottom = 336
        scroll.layoutIfNeededCount = 0
        Self.postKeyboard(name: UIResponder.keyboardWillHideNotification, top: 600, width: 393, height: 336)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5)
        XCTAssertEqual(scroll.verticalScrollIndicatorInsets.bottom, 0, accuracy: 0.5)
        XCTAssertEqual(scroll.layoutIfNeededCount, 0)
        withExtendedLifetime((nav, avoider)) {}
    }

    func testAvoiderSkipsDismissingViewControllerAndAlphaHiddenView() {
        let vc = DismissingViewController()
        vc.view.frame = CGRect(x: 0, y: 0, width: 393, height: 600)
        let scroll = LayoutTrackingScrollView(frame: vc.view.bounds)
        vc.view.addSubview(scroll)
        let avoider = ShinKeyboardAvoider(scrollView: scroll)

        vc.dismissing = true
        scroll.layoutIfNeededCount = 0
        Self.postKeyboard(name: UIResponder.keyboardWillShowNotification, top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5, "dismissing VC must skip keyboard avoidance")
        XCTAssertEqual(scroll.layoutIfNeededCount, 0)

        vc.dismissing = false
        vc.movingFromParent = true
        Self.postKeyboard(name: UIResponder.keyboardWillShowNotification, top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5, "popping VC must skip keyboard avoidance")
        XCTAssertEqual(scroll.layoutIfNeededCount, 0)

        vc.movingFromParent = false
        vc.view.alpha = 0
        Self.postKeyboard(name: UIResponder.keyboardWillShowNotification, top: 300, width: 393, height: 300)
        XCTAssertEqual(scroll.contentInset.bottom, 0, accuracy: 0.5, "alpha-hidden view must skip keyboard avoidance")
        XCTAssertEqual(scroll.layoutIfNeededCount, 0)
        withExtendedLifetime((vc, avoider)) {}
    }
}
#endif
