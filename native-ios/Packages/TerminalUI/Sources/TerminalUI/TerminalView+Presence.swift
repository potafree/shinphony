#if os(iOS)
import ShinKit
import ShinModels
import UIKit

/// A power source that never changes: the default until the app injects `ProcessInfoPowerStateSource`.
public struct StaticPowerStateSource: PowerStateSource {
    public let current: PowerStateSnapshot

    public init(_ snapshot: PowerStateSnapshot = .nominal) {
        current = snapshot
    }

    public static let nominal = StaticPowerStateSource()

    public func observe(_ handler: @escaping @Sendable (PowerStateSnapshot) -> Void) -> @Sendable () -> Void {
        {}
    }
}

/// Re-evaluates terminal presence when a presentation starts or its dismissal commits (#979 PW-B, P0-4).
///
/// Public UIKit only: the presented controller's `transitionCoordinator`, and a hidden probe view inside the
/// presented view that hears `willMove(toWindow: nil)` when the dismissal commits. A cancelled interactive
/// swipe-to-dismiss never removes the presented view, and a cancelled transition context posts nothing, so the
/// grid stays frozen while the sheet stays. The state itself is always read again from `presentedViewController`,
/// so a missed or early trigger can delay a re-evaluation but never produce a wrong state.
@MainActor
public enum TerminalCoverTracker {
    /// Posted (on the main thread) when a cover may have started or ended.
    public static let coverDidChangeNotification = Notification.Name("TerminalCoverTracker.coverDidChange")

    /// Call right after `present(_:animated:)`: re-evaluates when the presentation lands and when its dismissal
    /// commits.
    public static func track(_ presented: UIViewController) {
        watchDismissal(of: presented)
        if let coordinator = presented.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { context in
                MainActor.assumeIsolated { coverTransitionDidEnd(cancelled: context.isCancelled) }
            }
        }
        postSoon()
    }

    /// Tracks every controller presented above `root` (idempotent).
    public static func trackPresentations(from root: UIViewController?) {
        var next = root?.presentedViewController
        while let presented = next {
            track(presented)
            next = presented.presentedViewController
        }
    }

    /// A presentation or dismissal transition finished. Only a committed one re-evaluates, on the next run-loop
    /// turn, once UIKit has cleared `presentedViewController`.
    public static func coverTransitionDidEnd(cancelled: Bool) {
        guard !cancelled else { return }
        postSoon()
    }

    /// Installs the dismissal probe once per presented controller.
    static func watchDismissal(of presented: UIViewController) {
        guard let view = presented.viewIfLoaded else {
            // Not loaded yet: the presentation's own completion re-evaluates.
            return
        }
        guard !view.subviews.contains(where: { $0 is CoverDismissProbe }) else { return }
        let probe = CoverDismissProbe()
        probe.owner = presented
        view.addSubview(probe)
    }

    /// How much of the terminal a presented controller hides.
    static func coverKind(of presented: UIViewController) -> TerminalCoverKind {
        switch presented.modalPresentationStyle {
        case .fullScreen, .currentContext:
            return .full
        default:
            return .partial
        }
    }

    static func postSoon() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: coverDidChangeNotification, object: nil)
        }
    }
}

/// A hidden, zero-size view inside a presented controller's view. It leaves the window only when the dismissal
/// commits (or the presented controller covers itself full screen, which re-evaluates to the same state).
final class CoverDismissProbe: UIView {
    weak var owner: UIViewController?

    init() {
        super.init(frame: .zero)
        isHidden = true
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        accessibilityElementsHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        guard newWindow == nil, window != nil else { return }
        if let coordinator = owner?.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { context in
                MainActor.assumeIsolated { TerminalCoverTracker.coverTransitionDidEnd(cancelled: context.isCancelled) }
            }
        } else {
            TerminalCoverTracker.coverTransitionDidEnd(cancelled: false)
        }
    }
}

/// What a layout depends on. A layout whose key did not change does nothing (#979 PW-B): no overlay update, no
/// link scan, no frame.
struct TerminalLayoutKey: Equatable {
    var bounds: CGSize
    var safeArea: UIEdgeInsets
    var windowSize: CGSize
    var hint: CGFloat?
    var scale: CGFloat
    var cellSize: CGSize
    var isAltScreen: Bool
    var frozen: Bool
    var policy: OcclusionPolicy
    var generation: Int
}

/// #979 PW-B (P0-4): presence is evaluated from events only, through the pure `TerminalPresence` reducer. There
/// is no timer: the triggers are the view hierarchy (`didMoveToWindow`, `isHidden`), the owning controller's
/// appearance, window keyness, scene activation, committed modal dismissals (`TerminalCoverTracker`), and a
/// backstop on input (first responder, keys, touches, keyboard notifications) that re-reads presence before
/// acting on a stale grid.
extension TerminalView {
    /// The presence last applied, or the current one before the first evaluation.
    var presence: TerminalPresence { appliedPresence ?? evaluatePresence() }

    func evaluatePresence() -> TerminalPresence {
        let inWindow = onScreenOverride ?? (window != nil)
        let hasBeen = onScreenOverride != nil || hasBeenInWindow
        let cover = currentCover()
        evaluatedCover = cover
        return TerminalPresence.reduce(TerminalPresence.Input(
            inWindow: inWindow, hasBeenInWindow: hasBeen, isHidden: isHidden, cover: cover, appPhase: appPhase))
    }

    /// The cover read from the public view-controller chain and the window: a presented controller, or another
    /// window of this scene that took key above this one (an alert window).
    func currentCover() -> TerminalCoverKind {
        if let coverProvider { return coverProvider() }
        if let presented = owningViewController?.presentedViewController {
            TerminalCoverTracker.watchDismissal(of: presented)
            return TerminalCoverKind.maximum(overlayCover, TerminalCoverTracker.coverKind(of: presented))
        }
        if let window, !window.isKeyWindow, let key = window.windowScene?.keyWindow, key !== window,
           key.windowLevel > window.windowLevel {
            return TerminalCoverKind.maximum(overlayCover, .partial)
        }
        return overlayCover
    }

    /// Reads presence again and applies what changed. `forceFocus` re-reports focus even when nothing changed
    /// (the old `screenPresenceDidChange` contract).
    @discardableResult
    func reevaluatePresence(forceFocus: Bool = false) -> TerminalPresence {
        if window != nil { hasBeenInWindow = true }
        let next = evaluatePresence()
        if !next.blinkEnabled { cancelCanvasSelectionDrag() }
        let previous = appliedPresence
        guard next != previous || forceFocus else { return next }
        appliedPresence = next
        applyPresence(next, previous: previous, forceFocus: forceFocus)
        return next
    }

    /// The view moved on or off screen (window, hidden, a test override): re-evaluate and re-report focus.
    func screenPresenceDidChange() {
        reevaluatePresence(forceFocus: true)
    }

    private func applyPresence(_ next: TerminalPresence, previous: TerminalPresence?, forceFocus: Bool) {
        if forceFocus || next.focusReported != previous?.focusReported {
            if next.focusReported {
                controller.reportFocusIn(force: true)
            } else if previous != nil || forceFocus {
                controller.reportFocusOut()
            }
        }

        // RD-1: nothing is encoded or committed while nothing is drawn.
        renderLoop?.setVisible(next.renderEnabled)
        let onScreen = isOnScreen && evaluatedCover != .full
        if onScreen != lastOnScreen || forceFocus {
            if onScreen, controller.didReturn() {
                updateContentSize()
                setOffset(CGFloat(controller.scrollGeometry.maxOffset))
                needsFullFrame = true
                overlaysDeferred = true
            } else if !onScreen {
                controller.didHide()
            }
            lastOnScreen = onScreen
        }
        if !next.renderEnabled, previous?.renderEnabled != false {
            // Stop the link now: a capture already asked for would run under the cover.
            if frameClock.captureRequested || frameScheduled {
                captureDeferred = true
                frameClock.cancelCapture()
            }
            cancelLinkScan()
        } else if next.renderEnabled, previous?.renderEnabled == false || captureDeferred || overlaysDeferred {
            flushDeferredWork()
        }

        controller.blinker.setAppActive(appPhase != .background, at: controller.clock())
        controller.blinker.setOnScreen(next.blinkEnabled, at: controller.clock())
        updateCursorBlink()

        // The grid follows the cover: one layout when it freezes or unfreezes.
        if next.gridFrozen != previous?.gridFrozen {
            setNeedsLayout()
        }
    }

    /// Frames are drawn again: lay out what arrived while nothing was drawn, then capture once.
    private func flushDeferredWork() {
        if overlaysDeferred {
            overlaysDeferred = false
            updateOverlays()
        }
        if captureDeferred || frameScheduled {
            captureDeferred = false
            scheduleFrame(full: true)
        }
    }

    // MARK: Triggers

    func observePresenceTriggers() {
        let center = NotificationCenter.default
        for name in [UIWindow.didBecomeKeyNotification, UIWindow.didResignKeyNotification,
                     UIWindow.didBecomeHiddenNotification, UIWindow.didBecomeVisibleNotification] {
            center.addObserver(self, selector: #selector(windowPresenceDidChange(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(sceneDidActivate(_:)),
                           name: UIScene.didActivateNotification, object: nil)
        center.addObserver(self, selector: #selector(sceneWillDeactivate(_:)),
                           name: UIScene.willDeactivateNotification, object: nil)
        center.addObserver(self, selector: #selector(coverMayHaveChanged),
                           name: TerminalCoverTracker.coverDidChangeNotification, object: nil)
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillHideNotification,
                     UIResponder.keyboardWillChangeFrameNotification] {
            center.addObserver(self, selector: #selector(coverMayHaveChanged), name: name, object: nil)
        }
    }

    /// Window keyness: an alert in its own window takes key and gives it back.
    @objc func windowPresenceDidChange(_ note: Notification) {
        guard let target = windowIdentityOverride ?? window, (note.object as AnyObject?) === target else { return }
        reevaluatePresence()
    }

    @objc func sceneDidActivate(_ note: Notification) {
        guard let scene = window?.windowScene, note.object as? UIScene === scene else { return }
        if appPhase != .background { appPhase = .active }
        reevaluatePresence()
    }

    @objc func sceneWillDeactivate(_ note: Notification) {
        guard let scene = window?.windowScene, note.object as? UIScene === scene else { return }
        if appPhase != .background { appPhase = .inactive }
        reevaluatePresence()
    }

    @objc func coverMayHaveChanged() {
        reevaluatePresence()
    }

    // MARK: Power

    func observePowerState() {
        powerObservation?()
        let source = powerStateSource
        applyPowerState(source.current)
        powerObservation = source.observe { [weak self] snapshot in
            DispatchQueue.main.async { self?.applyPowerState(snapshot) }
        }
    }

    func applyPowerState(_ snapshot: PowerStateSnapshot) {
        frameClock.powerState = snapshot
        controller.blinker.setLowPowerMode(snapshot.isLowPowerMode, at: controller.clock())
        updateCursorBlink()
    }

    // MARK: Frame demand

    /// Slower than this, a deceleration is its tail and draws at 60 Hz instead of 120 (points per second).
    static let slowScrollSpeed: Double = 150

    /// Why the next capture is needed: a finger or fast fling (120 Hz), a slow deceleration tail (60 Hz), or
    /// output (60 Hz; 15-30 Hz under a partial cover).
    func frameDemand() -> FrameDemand {
        if scrollView.isTracking || scrollView.isDragging { return .scrollActive }
        if scrollView.isDecelerating {
            return scrollSpeed > Self.slowScrollSpeed ? .scrollActive : .scrollDecelerating
        }
        return appliedPresence?.outputDemand ?? .output
    }

    /// Records the user-driven scroll speed from consecutive offsets.
    func noteScrollSample() {
        let now = CACurrentMediaTime()
        let offset = scrollView.contentOffset.y
        if let last = lastScrollSample, now > last.time {
            scrollSpeed = Double(abs(offset - last.offset)) / (now - last.time)
        }
        lastScrollSample = (offset, now)
    }
}
#endif
