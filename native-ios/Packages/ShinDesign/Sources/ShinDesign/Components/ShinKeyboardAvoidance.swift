#if canImport(UIKit)
import UIKit

/// Keyboard avoidance for forms (moved from ServerUI's editor in R7d so every form shares it): the scroll view's bottom inset
/// grows by the part of the keyboard frame that overlaps it, and the focused
/// field is scrolled into the visible area with a small gap above the
/// keyboard. Works from keyboard frame notifications, so it also applies when
/// the frame is posted without a real window (host tests).
public enum ShinKeyboardAvoidance {
    public static let fieldGap: CGFloat = 8

    /// Height of the intersection between the scroll view's frame and the
    /// keyboard's end frame. The keyboard frame arrives in screen
    /// coordinates; offscreen (no window) it is treated as already being in
    /// the coordinates of the topmost ancestor.
    public static func overlapHeight(keyboardFrameInScreen: CGRect, scrollView: UIScrollView) -> CGFloat {
        let scrollFrame: CGRect
        let keyboardFrame: CGRect
        if let window = scrollView.window {
            keyboardFrame = window.convert(keyboardFrameInScreen, from: UIScreen.main.coordinateSpace)
            scrollFrame = scrollView.convert(scrollView.bounds, to: window)
        } else {
            keyboardFrame = keyboardFrameInScreen
            scrollFrame = scrollView.convert(scrollView.bounds, to: nil)
        }
        let overlap = scrollFrame.intersection(keyboardFrame)
        return overlap.isNull ? 0 : max(0, overlap.height)
    }

    /// Scrolls `target` into the scroll view's visible area, keeping at least
    /// `fieldGap` pt between its bottom edge and the bottom of the visible
    /// area (i.e. above the keyboard).
    public static func scrollToVisible(_ target: UIView, in scrollView: UIScrollView) {
        scrollView.layoutIfNeeded()
        let rect = target.convert(target.bounds, to: scrollView).insetBy(dx: 0, dy: -fieldGap)
        let top = scrollView.contentOffset.y + scrollView.adjustedContentInset.top
        let bottom = scrollView.contentOffset.y + scrollView.bounds.height - scrollView.adjustedContentInset.bottom
        var offsetY = scrollView.contentOffset.y
        if rect.maxY > bottom { offsetY += rect.maxY - bottom }
        if rect.minY < top { offsetY -= top - rect.minY }
        let minY = -scrollView.adjustedContentInset.top
        let maxY = max(minY, scrollView.contentSize.height - scrollView.bounds.height + scrollView.adjustedContentInset.bottom)
        offsetY = min(max(offsetY, minY), maxY)
        if abs(offsetY - scrollView.contentOffset.y) > 0.5 {
            scrollView.setContentOffset(CGPoint(x: scrollView.contentOffset.x, y: offsetY), animated: false)
        }
    }

    @MainActor public static func handleKeyboardNotification(
        _ notification: Notification,
        scrollView: UIScrollView,
        focusedTarget: () -> UIView?
    ) {
        guard let change = KeyboardChange(notification) else { return }
        apply(change, scrollView: scrollView, focusedTarget: focusedTarget)
    }

    /// The parts of a keyboard notification the avoidance uses (Sendable, so observers can hop to the main actor).
    public struct KeyboardChange: Sendable {
        public var frameInScreen: CGRect
        public var duration: Double
        public var curveRaw: Int
        public var isHiding: Bool

        public init(
            frameInScreen: CGRect,
            duration: Double = 0.25,
            curveRaw: Int = UIView.AnimationCurve.easeInOut.rawValue,
            isHiding: Bool = false
        ) {
            self.frameInScreen = frameInScreen
            self.duration = duration
            self.curveRaw = curveRaw
            self.isHiding = isHiding
        }

        public init?(_ notification: Notification) {
            guard let userInfo = notification.userInfo,
                  let rawFrame = userInfo[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue else { return nil }
            frameInScreen = rawFrame.cgRectValue
            duration = (userInfo[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.25
            curveRaw = (userInfo[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.intValue
                ?? UIView.AnimationCurve.easeInOut.rawValue
            isHiding = notification.name == UIResponder.keyboardWillHideNotification
        }
    }

    @MainActor public static func apply(_ change: KeyboardChange, scrollView: UIScrollView, focusedTarget: () -> UIView?) {
        let overlap = change.isHiding ? 0 : overlapHeight(keyboardFrameInScreen: change.frameInScreen, scrollView: scrollView)
        let duration = change.duration
        let curveRaw = change.curveRaw
        let options: UIView.AnimationOptions = UIView.AnimationCurve(rawValue: curveRaw) != nil
            ? UIView.AnimationOptions(rawValue: UInt(curveRaw) << 16) : []
        // UIKit evaluates the animation block synchronously to capture the final layout.
        withoutActuallyEscaping(focusedTarget) { escapingTarget in
            UIView.animate(withDuration: duration, delay: 0, options: options) {
                scrollView.contentInset.bottom = overlap
                scrollView.verticalScrollIndicatorInsets.bottom = overlap
                scrollView.layoutIfNeeded()
                if let target = escapingTarget() {
                    scrollToVisible(target, in: scrollView)
                }
            }
        }
    }

    public static func firstResponderTextField(in view: UIView) -> UITextField? {
        if let textField = view as? UITextField, textField.isFirstResponder { return textField }
        for subview in view.subviews {
            if let found = firstResponderTextField(in: subview) { return found }
        }
        return nil
    }

    /// The form-field container (`ShinTextField`) holding `textField`, or the
    /// text field itself when it is not wrapped in one.
    public static func fieldContainer(for textField: UITextField) -> UIView {
        var current: UIView = textField
        while let superview = current.superview {
            current = superview
            if superview is ShinTextField { break }
        }
        return current
    }

    public static func isEffectivelyVisible(_ view: UIView) -> Bool {
        var current: UIView? = view
        while let view = current {
            if view.isHidden || view.alpha <= 0.001 { return false }
            current = view.superview
        }
        return true
    }

    /// The first responder inside `view` (text field or text view), for forms that are not all text fields.
    public static func firstResponder(in view: UIView) -> UIView? {
        if view.isFirstResponder { return view }
        for subview in view.subviews {
            if let found = firstResponder(in: subview) { return found }
        }
        return nil
    }
}

/// R7d: owns the keyboard observers for one form. Keep it as long as the page (a stored property); it stops
/// observing when released. The focused field is tracked from the text field/view begin-editing notifications
/// (a field moved to while the keyboard is up is scrolled into view at once); its `ShinTextField` container is what
/// is kept visible.
@MainActor
public final class ShinKeyboardAvoider {
    /// Weak: a scroll view may own its avoider (see `ShinKeyboardAvoider.attach(to:)`).
    public private(set) weak var scrollView: UIScrollView?
    public private(set) weak var focused: UIView?
    private let focusedTarget: (() -> UIView?)?
    private var observers: [NSObjectProtocol] = []
    private var hasSeenWindow = false

    public convenience init(scrollView: UIScrollView, focusedTarget: (() -> UIView?)? = nil) {
        self.init(scrollView: scrollView, focusedTarget: focusedTarget, hasSeenWindow: scrollView.window != nil)
    }

    // Headless Catalyst tests can supply the prior attachment state without creating a UIWindow.
    init(scrollView: UIScrollView, focusedTarget: (() -> UIView?)? = nil, hasSeenWindow: Bool) {
        self.scrollView = scrollView
        self.hasSeenWindow = hasSeenWindow
        self.focusedTarget = focusedTarget
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillChangeFrameNotification,
                     UIResponder.keyboardWillHideNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                guard let change = ShinKeyboardAvoidance.KeyboardChange(note) else { return }
                MainActor.assumeIsolated { self?.apply(change) }
            })
        }
        for name in [UITextField.textDidBeginEditingNotification, UITextView.textDidBeginEditingNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let id = note.object.map { ObjectIdentifier($0 as AnyObject) }
                MainActor.assumeIsolated { self?.didBeginEditing(id) }
            })
        }
        for name in [UITextField.textDidEndEditingNotification, UITextView.textDidEndEditingNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let id = note.object.map { ObjectIdentifier($0 as AnyObject) }
                MainActor.assumeIsolated {
                    if let focused = self?.focused, ObjectIdentifier(focused) == id { self?.focused = nil }
                }
            })
        }
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    /// What stays above the keyboard: the caller's target, else the focused field's container.
    public var target: UIView? {
        if let focusedTarget, let view = focusedTarget() { return view }
        guard let scrollView else { return nil }
        let field = focused ?? ShinKeyboardAvoidance.firstResponder(in: scrollView)
        guard let field else { return nil }
        if let textField = field as? UITextField { return ShinKeyboardAvoidance.fieldContainer(for: textField) }
        return field
    }

    public func apply(_ change: ShinKeyboardAvoidance.KeyboardChange) {
        guard let scrollView else { return }
        guard canAvoidKeyboard(in: scrollView) else {
            if scrollView.contentInset.bottom > 0,
               change.isHiding
                   || change.frameInScreen.isEmpty
                   || (scrollView.window != nil
                       && ShinKeyboardAvoidance.overlapHeight(
                           keyboardFrameInScreen: change.frameInScreen,
                           scrollView: scrollView) == 0) {
                scrollView.contentInset.bottom = 0
                scrollView.verticalScrollIndicatorInsets.bottom = 0
            }
            return
        }
        ShinKeyboardAvoidance.apply(change, scrollView: scrollView) { [weak self] in self?.target }
    }

    private func didBeginEditing(_ id: ObjectIdentifier?) {
        guard let id, let scrollView, canAvoidKeyboard(in: scrollView),
              let view = Self.view(with: id, in: scrollView) else { return }
        focused = view
        if scrollView.contentInset.bottom > 0, let target { ShinKeyboardAvoidance.scrollToVisible(target, in: scrollView) }
    }

    /// Global keyboard notifications also reach offscreen and covered forms.
    /// Keep the windowless path only for forms rendered by headless host tests.
    private func canAvoidKeyboard(in scrollView: UIScrollView) -> Bool {
        let window = scrollView.window
        if window != nil { hasSeenWindow = true }
        guard ShinKeyboardAvoidance.isEffectivelyVisible(scrollView) else { return false }
        if let window {
            if let state = window.windowScene?.activationState,
               state != .foregroundActive && state != .foregroundInactive {
                return false
            }
        } else {
            guard !hasSeenWindow else { return false }
            let appHasAnySceneWindow = UIApplication.shared.connectedScenes.contains {
                ($0 as? UIWindowScene)?.windows.isEmpty == false
            }
            guard !appHasAnySceneWindow else { return false }
        }

        var responder: UIResponder? = scrollView
        while let current = responder {
            if let controller = current as? UIViewController {
                if controller.isBeingDismissed || controller.isMovingFromParent { return false }
                if let nav = controller.navigationController,
                   nav.isBeingDismissed || nav.topViewController !== controller { return false }
                return controller.presentedViewController == nil
                    && controller.navigationController?.presentedViewController == nil
            }
            responder = current.next
        }
        return true
    }

    private static var attachedKey: UInt8 = 0

    /// An avoider the scroll view keeps for its lifetime (for pages built by helpers that have nowhere to store
    /// one). Calling it again returns the same avoider.
    @discardableResult
    public static func attach(to scrollView: UIScrollView) -> ShinKeyboardAvoider {
        if let existing = objc_getAssociatedObject(scrollView, &attachedKey) as? ShinKeyboardAvoider { return existing }
        let avoider = ShinKeyboardAvoider(scrollView: scrollView)
        objc_setAssociatedObject(scrollView, &attachedKey, avoider, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return avoider
    }

    /// The text field or view inside `root` that posted the notification (matched by identity; only ours count).
    private static func view(with id: ObjectIdentifier, in root: UIView) -> UIView? {
        if ObjectIdentifier(root) == id { return root }
        for subview in root.subviews {
            if let found = view(with: id, in: subview) { return found }
        }
        return nil
    }
}
#endif
