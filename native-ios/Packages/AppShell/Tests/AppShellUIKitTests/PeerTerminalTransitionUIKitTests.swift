#if canImport(UIKit)
@testable import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

/// #1041: peer terminal switching (Terminal A -> Terminal B) uses Option B (Subtle Depth Cross-Fade)
/// instead of a misleading horizontal push slide, while keeping standard iOS push/pop for Home <-> Terminal
/// and non-terminal destinations.
@MainActor
final class PeerTerminalTransitionUIKitTests: XCTestCase {
    func testListToTerminalReturnsNilAnimator() {
        let list = UIViewController()
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: list)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let terminal = UIViewController()
        let nav = root.listNavigationController
        root.showPage(terminal, drawsOwnTopBar: true, animated: false)

        XCTAssertNil(nav.navigationController(nav, animationControllerFor: .push, from: list, to: terminal))
    }

    func testTerminalToListReturnsNilAnimator() {
        let list = UIViewController()
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: list)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let terminal = UIViewController()
        let nav = root.listNavigationController
        root.showPage(terminal, drawsOwnTopBar: true, animated: false)

        XCTAssertNil(nav.navigationController(nav, animationControllerFor: .pop, from: terminal, to: list))
    }

    func testTerminalToNonTerminalReturnsNilAnimator() {
        let list = UIViewController()
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: list)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let terminal = UIViewController()
        let settings = UIViewController()
        let nav = root.listNavigationController
        root.showPage(terminal, drawsOwnTopBar: true, animated: false)
        nav.markOwnTopBar(settings, false)

        XCTAssertNil(nav.navigationController(nav, animationControllerFor: .push, from: terminal, to: settings))
        XCTAssertNil(nav.navigationController(nav, animationControllerFor: .push, from: settings, to: terminal))
    }

    func testTerminalAToTerminalBReturnsPeerAnimatorAndPreservesStackAndBar() throws {
        let list = UIViewController()
        let root = ShellRootViewController(theme: .shinphonyDark, container: .navigationStack, list: list)
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        let terminalA = UIViewController()
        let terminalB = UIViewController()
        let nav = root.listNavigationController
        nav.reduceMotionProvider = { false }

        root.showPage(terminalA, drawsOwnTopBar: true, animated: false)
        nav.markOwnTopBar(terminalB, true)

        // Same VC must not trigger a peer transition.
        XCTAssertNil(nav.navigationController(nav, animationControllerFor: .push, from: terminalA, to: terminalA))

        let animator = try XCTUnwrap(
            nav.navigationController(nav, animationControllerFor: .push, from: terminalA, to: terminalB)
                as? PeerTerminalTransitionAnimator
        )
        XCTAssertEqual(animator.transitionDuration(using: nil), PeerTerminalTransitionAnimator.normalDuration, accuracy: 0.0001)
        XCTAssertEqual(PeerTerminalTransitionAnimator.normalDuration, 0.20, accuracy: 0.0001)
        XCTAssertEqual(PeerTerminalTransitionAnimator.dampingRatio, 0.94, accuracy: 0.0001)
        XCTAssertEqual(PeerTerminalTransitionAnimator.initialScale, 0.985, accuracy: 0.0001)

        // Run the animator against a real container + views.
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let fromVC = UIViewController()
        let toVC = UIViewController()
        fromVC.view.frame = container.bounds
        container.addSubview(fromVC.view)
        let context = StubTransitionContext(
            containerView: container,
            fromVC: fromVC,
            toVC: toVC,
            isAnimated: true,
            finalFrame: container.bounds
        )
        let completed = expectation(description: "peer transition completes")
        context.onComplete = { _ in completed.fulfill() }

        animator.animateTransition(using: context)

        // Immediately after start: fromView stays static (no offscreen flatten pass), toView is inserted above.
        XCTAssertEqual(fromVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(fromVC.view.transform, .identity)
        XCTAssertTrue(toVC.view.superview === container)
        XCTAssertEqual(container.subviews.last, toVC.view)
        XCTAssertEqual(toVC.view.frame, container.bounds)

        wait(for: [completed], timeout: 2.0)

        XCTAssertEqual(context.completedResult, true)
        XCTAssertEqual(toVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(toVC.view.transform, .identity)
        XCTAssertEqual(fromVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(fromVC.view.transform, .identity)
        XCTAssertNil(fromVC.view.superview)
        XCTAssertTrue(toVC.view.superview === container)

        // Headless Catalyst tests have no UIWindow, so verify the animated setViewControllers call directly
        // and verify stack/bar invariants with a synchronous switch (same pattern as ShellUI3Tests).
        var recordedSets: [([UIViewController], Bool)] = []
        nav.onSetViewControllers = { vcs, animated in recordedSets.append((vcs, animated)) }
        root.showPage(terminalB, drawsOwnTopBar: true, animated: true)
        XCTAssertEqual(recordedSets.last?.1, true)
        XCTAssertEqual(recordedSets.last?.0.count, 2)
        XCTAssertTrue(recordedSets.last?.0.first === list)
        XCTAssertTrue(recordedSets.last?.0.last === terminalB)

        root.showPage(terminalB, drawsOwnTopBar: true, animated: false)
        XCTAssertEqual(nav.viewControllers.count, 2)
        XCTAssertTrue(nav.viewControllers.first === list)
        XCTAssertTrue(nav.viewControllers.last === terminalB)
        XCTAssertTrue(nav.isNavigationBarHidden)

        nav.navigationController(nav, willShow: list, animated: true)
        XCTAssertFalse(nav.isNavigationBarHidden)
        nav.navigationController(nav, didShow: terminalB, animated: true)
        XCTAssertTrue(nav.isNavigationBarHidden)
    }

    func testShellTerminalPageViewControllerPeerSwitchReturnsAnimator() throws {
        let nav = ShellNavigationController()
        nav.reduceMotionProvider = { false }
        let pageA = ShellTerminalPageViewController(title: "A", content: UIViewController())
        let pageB = ShellTerminalPageViewController(title: "B", content: UIViewController())
        let animator = nav.navigationController(nav, animationControllerFor: .push, from: pageA, to: pageB)
        XCTAssertTrue(animator is PeerTerminalTransitionAnimator)
    }

    func testCancelledTransitionRestoresStateAndRemovesToView() {
        let animator = PeerTerminalTransitionAnimator(reduceMotion: { false })
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let fromVC = UIViewController()
        let toVC = UIViewController()
        fromVC.view.frame = container.bounds
        container.addSubview(fromVC.view)
        let context = StubTransitionContext(
            containerView: container,
            fromVC: fromVC,
            toVC: toVC,
            isAnimated: true,
            finalFrame: container.bounds
        )
        let completed = expectation(description: "cancelled transition completes")
        context.onComplete = { _ in completed.fulfill() }

        animator.animateTransition(using: context)
        context.isCancelled = true
        let interruptible = animator.interruptibleAnimator(using: context)
        if let propertyAnimator = interruptible as? UIViewPropertyAnimator {
            propertyAnimator.stopAnimation(false)
            propertyAnimator.finishAnimation(at: .start)
        } else {
            interruptible.stopAnimation(true)
        }

        wait(for: [completed], timeout: 2.0)

        XCTAssertEqual(context.completedResult, false)
        XCTAssertNil(toVC.view.superview)
        XCTAssertTrue(fromVC.view.superview === container)
        XCTAssertEqual(toVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(toVC.view.transform, .identity)
        XCTAssertEqual(fromVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(fromVC.view.transform, .identity)
    }

    func testReduceMotionReturnsZeroDurationAndCompletesImmediately() throws {
        let nav = ShellNavigationController()
        nav.reduceMotionProvider = { true }
        let pageA = UIViewController()
        let pageB = UIViewController()
        nav.markOwnTopBar(pageA, true)
        nav.markOwnTopBar(pageB, true)

        let animator = try XCTUnwrap(
            nav.navigationController(nav, animationControllerFor: .push, from: pageA, to: pageB)
                as? PeerTerminalTransitionAnimator
        )
        XCTAssertEqual(animator.transitionDuration(using: nil), 0.0)

        let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let fromVC = UIViewController()
        let toVC = UIViewController()
        fromVC.view.frame = container.bounds
        container.addSubview(fromVC.view)
        let context = StubTransitionContext(
            containerView: container,
            fromVC: fromVC,
            toVC: toVC,
            isAnimated: true,
            finalFrame: container.bounds
        )
        XCTAssertEqual(animator.transitionDuration(using: context), 0.0)

        animator.animateTransition(using: context)

        XCTAssertEqual(context.completedResult, true)
        XCTAssertEqual(toVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(toVC.view.transform, .identity)
        XCTAssertEqual(fromVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(fromVC.view.transform, .identity)
        XCTAssertNil(fromVC.view.superview)
        XCTAssertTrue(toVC.view.superview === container)
    }

    func testNonAnimatedContextCompletesImmediately() {
        let animator = PeerTerminalTransitionAnimator(reduceMotion: { false })
        let container = UIView(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let fromVC = UIViewController()
        let toVC = UIViewController()
        fromVC.view.frame = container.bounds
        container.addSubview(fromVC.view)
        let context = StubTransitionContext(
            containerView: container,
            fromVC: fromVC,
            toVC: toVC,
            isAnimated: false,
            finalFrame: container.bounds
        )

        animator.animateTransition(using: context)

        XCTAssertEqual(context.completedResult, true)
        XCTAssertEqual(toVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(toVC.view.transform, .identity)
        XCTAssertEqual(fromVC.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(fromVC.view.transform, .identity)
        XCTAssertNil(fromVC.view.superview)
        XCTAssertTrue(toVC.view.superview === container)
    }

    func testSplitViewPeerSwitchUsesPeerAnimatorWhileDashboardRemainsUnanimated() {
        let dashboard = UIViewController()
        let root = ShellRootViewController(theme: .shinphonyDark, container: .splitView, list: UIViewController(), placeholder: dashboard)
        HostRender.host(root, size: HostRender.Device.iPad.size)
        let contentNav = root.contentNavigationController
        contentNav.reduceMotionProvider = { false }
        var recordedSets: [([UIViewController], Bool)] = []
        contentNav.onSetViewControllers = { vcs, animated in recordedSets.append((vcs, animated)) }

        let terminalA = UIViewController()
        let terminalB = UIViewController()

        root.showPage(terminalA, drawsOwnTopBar: true, animated: true)
        XCTAssertEqual(recordedSets.last?.1, false, "Dashboard -> Terminal must stay un-animated on splitView")
        XCTAssertNil(contentNav.navigationController(contentNav, animationControllerFor: .push, from: dashboard, to: terminalA))
        XCTAssertTrue(contentNav.topViewController === terminalA)

        contentNav.markOwnTopBar(terminalB, true)
        let resolvedAnimator = contentNav.navigationController(contentNav, animationControllerFor: .push, from: terminalA, to: terminalB)
        XCTAssertTrue(resolvedAnimator is PeerTerminalTransitionAnimator)

        root.showPage(terminalB, drawsOwnTopBar: true, animated: true)
        XCTAssertEqual(recordedSets.last?.1, true, "Terminal A -> Terminal B must animate on splitView")
        XCTAssertEqual(recordedSets.last?.0.count, 1)
        XCTAssertTrue(recordedSets.last?.0.first === terminalB)

        root.showPage(terminalB, drawsOwnTopBar: true, animated: false)
        XCTAssertEqual(contentNav.viewControllers.count, 1)
        XCTAssertTrue(contentNav.topViewController === terminalB)
        XCTAssertTrue(contentNav.isNavigationBarHidden)
        XCTAssertEqual(terminalB.view.alpha, 1.0, accuracy: 0.0001)
        XCTAssertEqual(terminalB.view.transform, .identity)

        XCTAssertNil(contentNav.navigationController(contentNav, animationControllerFor: .pop, from: terminalB, to: dashboard))
        root.showEmptyContent(animated: false)
        XCTAssertEqual(recordedSets.last?.1, false)
        XCTAssertTrue(contentNav.topViewController === dashboard)
    }

    func testCollapsedSplitViewPeerSwitchAnimatesAndKeepsBarHidden() {
        let root = ShellRootViewController(theme: .shinphonyDark, container: .splitView, list: UIViewController())
        HostRender.host(root, size: HostRender.Device.iPhone.size)
        root.terminalHasWindow = { _ in true }
        let contentNav = root.contentNavigationController
        contentNav.reduceMotionProvider = { false }
        var recordedSets: [([UIViewController], Bool)] = []
        contentNav.onSetViewControllers = { vcs, animated in recordedSets.append((vcs, animated)) }

        let terminalA = UIViewController()
        let terminalB = UIViewController()
        root.showPage(terminalA, drawsOwnTopBar: true, animated: false)
        XCTAssertEqual(recordedSets.last?.1, false)
        XCTAssertTrue(contentNav.isNavigationBarHidden)

        root.showPage(terminalB, drawsOwnTopBar: true, animated: true)
        XCTAssertEqual(recordedSets.last?.1, true)
        XCTAssertTrue(recordedSets.last?.0.first === terminalB)
        XCTAssertTrue(contentNav.navigationController(contentNav, animationControllerFor: .push, from: terminalA, to: terminalB) is PeerTerminalTransitionAnimator)
        XCTAssertTrue(contentNav.isNavigationBarHidden)
    }
}

@MainActor
private final class StubTransitionContext: NSObject, UIViewControllerContextTransitioning {
    let containerView: UIView
    private let fromVC: UIViewController
    private let toVC: UIViewController
    let isAnimated: Bool
    let isInteractive = false
    var isCancelled = false
    private let finalFrame: CGRect
    var completedResult: Bool?
    var onComplete: ((Bool) -> Void)?

    init(
        containerView: UIView,
        fromVC: UIViewController,
        toVC: UIViewController,
        isAnimated: Bool,
        finalFrame: CGRect
    ) {
        self.containerView = containerView
        self.fromVC = fromVC
        self.toVC = toVC
        self.isAnimated = isAnimated
        self.finalFrame = finalFrame
        super.init()
    }

    var transitionWasCancelled: Bool { isCancelled }
    var presentationStyle: UIModalPresentationStyle { .none }
    var targetTransform: CGAffineTransform { .identity }

    func updateInteractiveTransition(_ percentComplete: CGFloat) {}
    func finishInteractiveTransition() {}
    func cancelInteractiveTransition() { isCancelled = true }
    func pauseInteractiveTransition() {}

    func completeTransition(_ didComplete: Bool) {
        completedResult = didComplete
        onComplete?(didComplete)
    }

    func viewController(forKey key: UITransitionContextViewControllerKey) -> UIViewController? {
        switch key {
        case .from: return fromVC
        case .to: return toVC
        default: return nil
        }
    }

    func view(forKey key: UITransitionContextViewKey) -> UIView? {
        switch key {
        case .from: return fromVC.view
        case .to: return toVC.view
        default: return nil
        }
    }

    func initialFrame(for vc: UIViewController) -> CGRect {
        vc === fromVC ? finalFrame : .zero
    }

    func finalFrame(for vc: UIViewController) -> CGRect {
        vc === toVC ? finalFrame : finalFrame
    }
}
#endif
