#if canImport(UIKit)
import ShinDesign
import UIKit

/// The system navigation bar in its default appearance, so iOS 26+ draws Liquid Glass (D2); hidden while a terminal
/// page is on top. Large titles are enabled on the bar and opt-in per page (`largeTitleDisplayMode = .always`).
@MainActor
public final class ShellNavigationController: UINavigationController, UINavigationControllerDelegate, UIGestureRecognizerDelegate, ShellThemeable {

    var onReturnToRoot: (() -> Void)?
    var onVisiblePageChanged: (() -> Void)?
    var onSetViewControllers: (([UIViewController], Bool) -> Void)?
    /// A page can veto native back while it owns an interaction.
    public var allowsInteractivePop: ((UIViewController) -> Bool)?
    private weak var originalPopDelegate: (any UIGestureRecognizerDelegate)?
    private var ownsPopDelegate = false
    private var originalPopEnabled = true
    private var hadPredecessor = false
    /// Optional per-page override for pages (such as the split-view Home dashboard) that hide the empty system
    /// navigation bar beside the sidebar without claiming to draw a terminal top bar (#882).
    public var hidesBarForPage: ((UIViewController) -> Bool)?
    /// Injectable for deterministic tests; defaults to `UIAccessibility.isReduceMotionEnabled`.
    var reduceMotionProvider: () -> Bool = { UIAccessibility.isReduceMotionEnabled }
    private let ownTopBarPages = NSHashTable<UIViewController>.weakObjects()

    override public func viewDidLoad() {
        super.viewDidLoad()
        delegate = self
        navigationBar.prefersLargeTitles = true
        viewControllers.forEach(Self.optInLargeTitles)
        updateEdgePopPolicy()
    }

    /// A page that left `.automatic` would inherit the large title; only pages that ask with `.always` get it.
    static func optInLargeTitles(_ page: UIViewController) {
        if page.navigationItem.largeTitleDisplayMode == .automatic {
            page.navigationItem.largeTitleDisplayMode = .never
        }
    }

    /// The bar follows the page that is about to show. A push made while another transition runs (New session's
    /// sheet leaving) is deferred by UIKit, so `topViewController` right after `pushViewController` is still the list
    /// and the system bar stayed over the terminal page's own bar (NR-98d). This also covers interactive pops.
    public func navigationController(_ navigationController: UINavigationController, willShow viewController: UIViewController, animated: Bool) {
        setNavigationBarHidden(hidesBar(under: viewController), animated: animated)
        // #960 (IMG_3994): an edge swipe that starts a pop shows the bar for the page below; when the swipe is
        // cancelled the terminal page stays on top with the system `<` bar floating over its own top bar. Put the
        // bar back for the page that actually stays.
        if let coordinator = viewController.transitionCoordinator, coordinator.isInteractive {
            coordinator.notifyWhenInteractionChanges { [weak self] context in
                guard let self, context.isCancelled, let source = context.viewController(forKey: .from) else { return }
                self.setNavigationBarHidden(self.hidesBar(under: source), animated: false)
            }
        }
    }

    /// Whatever transition ran, the bar ends matching the page that is shown (#960).
    public func navigationController(_ navigationController: UINavigationController, didShow viewController: UIViewController, animated: Bool) {
        let hidden = hidesBar(under: viewController)
        if isNavigationBarHidden != hidden { setNavigationBarHidden(hidden, animated: false) }
        updateEdgePopPolicy()
        notifyRootIfNeeded()
        onVisiblePageChanged?()
    }

    /// Peer terminal switches (Terminal A -> Terminal B) use Subtle Depth Cross-Fade instead of a horizontal push slide
    /// (#1041). Home <-> Terminal and terminal <-> non-terminal keep UIKit's standard push/pop and edge swipe-back.
    public func navigationController(
        _ navigationController: UINavigationController,
        animationControllerFor operation: UINavigationController.Operation,
        from fromVC: UIViewController,
        to toVC: UIViewController
    ) -> (any UIViewControllerAnimatedTransitioning)? {
        guard isTerminalPage(fromVC), isTerminalPage(toVC), fromVC !== toVC else { return nil }
        return PeerTerminalTransitionAnimator(reduceMotion: reduceMotionProvider)
    }

    public func apply(theme: ShinTheme) {
        // D2: system default background (Liquid Glass on iOS 26+, system chrome before); only titles and tint are ours.
        // Scroll-edge and compact stay nil so UIKit derives them (transparent at the scroll edge).
        let appearance = UINavigationBarAppearance()
        appearance.configureWithDefaultBackground()
        appearance.titleTextAttributes = [.foregroundColor: theme.text.uiColor]
        appearance.largeTitleTextAttributes = [.foregroundColor: theme.text.uiColor]
        navigationBar.standardAppearance = appearance
        navigationBar.scrollEdgeAppearance = nil
        navigationBar.compactAppearance = nil
        navigationBar.compactScrollEdgeAppearance = nil
        navigationBar.tintColor = theme.accent.uiColor
        view.backgroundColor = theme.frame.uiColor
    }

    override public func pushViewController(_ viewController: UIViewController, animated: Bool) {
        Self.optInLargeTitles(viewController)
        super.pushViewController(viewController, animated: animated)
        if viewControllers.count > 1 { hadPredecessor = true }
        setNavigationBarHidden(hidesBar(under: viewController), animated: animated)
        if !animated {
            updateEdgePopPolicy()
            onVisiblePageChanged?()
        }
    }

    @discardableResult
    override public func popViewController(animated: Bool) -> UIViewController? {
        let popped = super.popViewController(animated: animated)
        afterPop(animated: animated)
        return popped
    }

    @discardableResult
    override public func popToRootViewController(animated: Bool) -> [UIViewController]? {
        let popped = super.popToRootViewController(animated: animated)
        afterPop(animated: animated)
        return popped
    }

    override public func setViewControllers(_ viewControllers: [UIViewController], animated: Bool) {
        viewControllers.forEach(Self.optInLargeTitles)
        super.setViewControllers(viewControllers, animated: animated)
        onSetViewControllers?(viewControllers, animated)
        if viewControllers.count > 1 { hadPredecessor = true }
        setNavigationBarHidden(viewControllers.last.map(hidesBar(under:)) ?? false, animated: animated)
        if !animated {
            updateEdgePopPolicy()
            onVisiblePageChanged?()
        }
    }

    func markOwnTopBar(_ page: UIViewController, _ drawsOwnTopBar: Bool) {
        if drawsOwnTopBar {
            ownTopBarPages.add(page)
        } else {
            ownTopBarPages.remove(page)
        }
    }

    func drawsOwnTopBar(_ page: UIViewController) -> Bool {
        ownTopBarPages.contains(page)
    }

    public func updateBarVisibility(animated: Bool) {
        guard transitionCoordinator == nil else { return }
        setNavigationBarHidden(topViewController.map(hidesBar(under:)) ?? false, animated: animated)
    }

    func isTerminalPage(_ page: UIViewController) -> Bool {
        page is ShellTerminalPageViewController || drawsOwnTopBar(page)
    }

    private func hidesBar(under page: UIViewController) -> Bool {
        isTerminalPage(page) || (hidesBarForPage?(page) == true)
    }

    private func afterPop(animated: Bool) {
        guard transitionCoordinator == nil else { return }
        updateBarVisibility(animated: animated)
        updateEdgePopPolicy()
        notifyRootIfNeeded()
        onVisiblePageChanged?()
    }

    private func notifyRootIfNeeded() {
        let returned = hadPredecessor && viewControllers.count <= 1
        hadPredecessor = viewControllers.count > 1
        if returned { onReturnToRoot?() }
    }

    private func updateEdgePopPolicy() {
        guard isViewLoaded, let gesture = interactivePopGestureRecognizer else { return }
        let terminal = topViewController.map(isTerminalPage) ?? false
        if terminal, !ownsPopDelegate {
            originalPopDelegate = gesture.delegate
            originalPopEnabled = gesture.isEnabled
            gesture.delegate = self
            if viewControllers.count > 1 && !gesture.isEnabled { gesture.isEnabled = true }
            ownsPopDelegate = true
        } else if !terminal, ownsPopDelegate {
            if gesture.delegate === self {
                gesture.delegate = originalPopDelegate
                if gesture.isEnabled != originalPopEnabled { gesture.isEnabled = originalPopEnabled }
            }
            ownsPopDelegate = false
        }
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === interactivePopGestureRecognizer,
              viewControllers.count > 1, transitionCoordinator == nil,
              presentedViewController == nil, let top = topViewController,
              top.presentedViewController == nil else { return false }
        return allowsInteractivePop?(top) != false
    }
}
#endif
