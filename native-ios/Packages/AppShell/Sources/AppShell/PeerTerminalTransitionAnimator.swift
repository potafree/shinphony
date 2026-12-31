#if canImport(UIKit)
import UIKit

/// Option B ("Subtle Depth Cross-Fade", #1041) for peer terminal switches (Terminal A -> Terminal B).
/// Keeps `fromView` static to avoid a second offscreen compositing flatten pass, settles `toView` layout before scaling
/// so `keyboardLayoutGuide` does not jump, and snaps cleanly with zero duration when Reduce Motion is enabled.
@MainActor
public final class PeerTerminalTransitionAnimator: NSObject, UIViewControllerAnimatedTransitioning {
    public static let normalDuration: TimeInterval = 0.20
    public static let dampingRatio: CGFloat = 0.94
    public static let initialScale: CGFloat = 0.985

    private let reduceMotion: () -> Bool
    private var activeAnimator: UIViewPropertyAnimator?

    public init(reduceMotion: @escaping () -> Bool = { UIAccessibility.isReduceMotionEnabled }) {
        self.reduceMotion = reduceMotion
        super.init()
    }

    public func transitionDuration(using transitionContext: (any UIViewControllerContextTransitioning)?) -> TimeInterval {
        reduceMotion() ? 0.0 : Self.normalDuration
    }

    public func animateTransition(using transitionContext: any UIViewControllerContextTransitioning) {
        if let activeAnimator {
            if activeAnimator.state == .inactive {
                activeAnimator.startAnimation()
            }
            return
        }
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let toVC = transitionContext.viewController(forKey: .to),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view,
              let toView = transitionContext.view(forKey: .to) ?? toVC.view
        else {
            transitionContext.completeTransition(false)
            return
        }

        let container = transitionContext.containerView
        toView.frame = transitionContext.finalFrame(for: toVC)
        container.addSubview(toView)
        // Settle keyboardLayoutGuide before applying scale so the keybar does not jump.
        toView.layoutIfNeeded()

        // Keep fromView static so Core Animation does not flatten a second offscreen pass.
        fromView.alpha = 1.0
        fromView.transform = .identity

        if reduceMotion() || !transitionContext.isAnimated {
            toView.alpha = 1.0
            toView.transform = .identity
            fromView.removeFromSuperview()
            transitionContext.completeTransition(true)
            return
        }

        toView.alpha = 0.0
        toView.transform = CGAffineTransform(scaleX: Self.initialScale, y: Self.initialScale)

        let animator = makePropertyAnimator(using: transitionContext, fromView: fromView, toView: toView)
        activeAnimator = animator
        animator.startAnimation()
    }

    public func interruptibleAnimator(
        using transitionContext: any UIViewControllerContextTransitioning
    ) -> any UIViewImplicitlyAnimating {
        if let activeAnimator { return activeAnimator }
        guard let fromVC = transitionContext.viewController(forKey: .from),
              let toVC = transitionContext.viewController(forKey: .to),
              let fromView = transitionContext.view(forKey: .from) ?? fromVC.view,
              let toView = transitionContext.view(forKey: .to) ?? toVC.view
        else {
            return UIViewPropertyAnimator(duration: 0.0, curve: .linear)
        }
        let container = transitionContext.containerView
        toView.frame = transitionContext.finalFrame(for: toVC)
        container.addSubview(toView)
        toView.layoutIfNeeded()
        fromView.alpha = 1.0
        fromView.transform = .identity
        if !reduceMotion(), transitionContext.isAnimated {
            toView.alpha = 0.0
            toView.transform = CGAffineTransform(scaleX: Self.initialScale, y: Self.initialScale)
        }
        let animator = makePropertyAnimator(using: transitionContext, fromView: fromView, toView: toView)
        activeAnimator = animator
        return animator
    }

    public func animationEnded(_ transitionCompleted: Bool) {
        activeAnimator = nil
    }

    private func makePropertyAnimator(
        using transitionContext: any UIViewControllerContextTransitioning,
        fromView: UIView,
        toView: UIView
    ) -> UIViewPropertyAnimator {
        let duration = transitionDuration(using: transitionContext)
        let animator = UIViewPropertyAnimator(duration: duration, dampingRatio: Self.dampingRatio) {
            toView.alpha = 1.0
            toView.transform = .identity
        }
        animator.addCompletion { [weak self] _ in
            self?.activeAnimator = nil
            let cancelled = transitionContext.transitionWasCancelled
            toView.transform = .identity
            toView.alpha = 1.0
            fromView.transform = .identity
            fromView.alpha = 1.0
            if cancelled {
                toView.removeFromSuperview()
            } else {
                fromView.removeFromSuperview()
            }
            transitionContext.completeTransition(!cancelled)
        }
        return animator
    }
}
#endif
