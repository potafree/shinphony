#if canImport(UIKit)
import ObjectiveC
import UIKit

/// Mac Catalyst host tests have no `UIWindow` (no NSApplication), so `additionalSafeAreaInsets` never reaches
/// `safeAreaInsets` and the safe area stays the whole view. This swaps a loaded controller's plain root `UIView` for
/// a subclass that reports fixed insets, which drives `safeAreaLayoutGuide` (and scroll views' adjusted insets) like
/// a real Duo status rail or iPhone status bar.
final class ForcedSafeAreaInsetView: UIView {
    nonisolated(unsafe) static var forced: [ObjectIdentifier: UIEdgeInsets] = [:]

    override var safeAreaInsets: UIEdgeInsets { Self.forced[ObjectIdentifier(self)] ?? super.safeAreaInsets }
}

@MainActor
enum ForcedSafeArea {
    /// Loads `controller`'s view and gives it `insets`; call before `HostRender.host`.
    static func apply(_ insets: UIEdgeInsets, to controller: UIViewController) {
        controller.loadViewIfNeeded()
        let view: UIView = controller.view
        precondition(type(of: view) == UIView.self || view is ForcedSafeAreaInsetView, "root view must be a plain UIView")
        object_setClass(view, ForcedSafeAreaInsetView.self)
        ForcedSafeAreaInsetView.forced[ObjectIdentifier(view)] = insets
        view.safeAreaInsetsDidChange()
        view.setNeedsLayout()
    }
}
#endif
