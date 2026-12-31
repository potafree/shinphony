#if canImport(UIKit)
import Foundation
import ShinDesign
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// Single direct-touch gesture recognizer owning BOTH Tap (< 180 ms, < 10 pt travel, 0 ms scroll delay) AND
/// Dual-Trigger Scrub (180 ms single-shot hold while stationary < 8 pt OR upward cone drag up >= 10 && up >= 1.25 * |dx|).
///
/// Energy invariant (NR15 / M128): uses ONLY a single-shot cancellable DispatchWorkItem behind an injectable
/// `holdScheduler` (0 repeating timers, 0 Task.sleep loops).
@MainActor
public final class SwitcherPressScrubRecognizer: UIGestureRecognizer, UIGestureRecognizerDelegate {
    public typealias CancelTimer = () -> Void

    public static let holdDuration: TimeInterval = 0.18
    public static let tapMaxTravel: CGFloat = 10
    public static let holdMaxTravel: CGFloat = 8
    public static let horizontalFailThreshold: CGFloat = 6
    public static let upwardDragThreshold: CGFloat = 10
    public static let upwardConeSlope: CGFloat = 1.25
    public static let downwardFailThreshold: CGFloat = 10

    public var onTap: (() -> Void)?
    public var onScrubBegan: ((CGPoint) -> Void)?
    public var onScrubChanged: ((CGPoint) -> Void)?
    public var onScrubEnded: ((CGPoint) -> Void)?
    public var onScrubCancelled: (() -> Void)?

    public var permitsStart: (() -> Bool)?
    public var coordinateSpaceView: (() -> UIView?)?
    public weak var enclosingScrollView: UIScrollView?
    public weak var largeContentViewerExclusionRecognizer: UIGestureRecognizer?

    public var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    public var holdScheduler: (TimeInterval, @escaping @MainActor () -> Void) -> CancelTimer = { delay, work in
        let item = DispatchWorkItem {
            MainActor.assumeIsolated { work() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    private enum Mode {
        case idle
        case pending
        case scrub
        case finished
    }

    public private(set) var didFailInCurrentStroke = false
    private var mode: Mode = .idle
    private weak var activeTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var lastPoint: CGPoint = .zero
    private var startTimestamp: TimeInterval = 0
    private var maxTravel: CGFloat = 0
    private var didFailHorizontal = false
    private var holdToken = 0
    private var cancelHoldTimer: CancelTimer?

    public override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        cancelsTouchesInView = true
        delegate = self
    }

    public var isScrubbing: Bool { mode == .scrub }

    public func cancelActiveInteraction() {
        cancelTimer()
        let wasScrubbing = (mode == .scrub)
        mode = .idle
        activeTouch = nil
        maxTravel = 0
        didFailHorizontal = false
        if state == .began || state == .changed {
            state = .cancelled
        } else if state == .possible && wasScrubbing {
            state = .cancelled
        }
        if wasScrubbing {
            onScrubCancelled?()
        }
    }

    private func cancelTimer() {
        holdToken += 1
        cancelHoldTimer?()
        cancelHoldTimer = nil
    }

    private func referenceView() -> UIView? {
        coordinateSpaceView?() ?? view?.window ?? view
    }

    // MARK: - UIKit touch overrides

    public override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if activeTouch != nil || touches.count > 1 || (event.allTouches?.count ?? 1) > 1 {
            handleSecondTouch()
            return
        }
        guard let touch = touches.first, touch.type == .direct else {
            state = .failed
            return
        }
        activeTouch = touch
        let point = touch.location(in: referenceView())
        let timestamp = touch.timestamp > 0 ? touch.timestamp : clock()
        beginTracking(at: point, timestamp: timestamp)
    }

    public override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        if (event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 0) > 1 {
            handleSecondTouch()
            return
        }
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let point = touch.location(in: referenceView())
        let timestamp = touch.timestamp > 0 ? touch.timestamp : clock()
        moveTracking(to: point, timestamp: timestamp)
    }

    public override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = activeTouch, touches.contains(touch) else { return }
        let point = touch.location(in: referenceView())
        let timestamp = touch.timestamp > 0 ? touch.timestamp : clock()
        endTracking(at: point, timestamp: timestamp)
    }

    public override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        cancelTracking()
    }

    public override func reset() {
        super.reset()
        cancelTimer()
        activeTouch = nil
        mode = .idle
        maxTravel = 0
        didFailHorizontal = false
        didFailInCurrentStroke = false
    }

    // MARK: - Shared deterministic state machine

    private func beginTracking(at point: CGPoint, timestamp: TimeInterval) {
        cancelTimer()
        guard permitsStart?() != false else {
            mode = .finished
            state = .failed
            return
        }
        if let scroll = enclosingScrollView, scroll.isDragging || scroll.isDecelerating {
            mode = .finished
            state = .failed
            return
        }
        startPoint = point
        lastPoint = point
        startTimestamp = timestamp
        maxTravel = 0
        didFailHorizontal = false
        didFailInCurrentStroke = false
        mode = .pending
        ShinHaptics.prepare()

        holdToken += 1
        let token = holdToken
        cancelHoldTimer = holdScheduler(Self.holdDuration) { [weak self] in
            self?.holdDeadlineFired(token: token)
        }
    }

    private func holdDeadlineFired(token: Int) {
        guard token == holdToken, mode == .pending, !didFailHorizontal else { return }
        cancelHoldTimer = nil
        guard maxTravel < Self.holdMaxTravel,
              permitsStart?() != false,
              enclosingScrollView?.isDragging != true,
              enclosingScrollView?.isDecelerating != true else {
            mode = .finished
            state = .failed
            return
        }
        mode = .scrub
        state = .began
        onScrubBegan?(lastPoint)
    }

    private func moveTracking(to point: CGPoint, timestamp: TimeInterval) {
        lastPoint = point
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let up = -dy
        let dist = hypot(dx, dy)
        maxTravel = max(maxTravel, dist)

        switch mode {
        case .pending:
            if enclosingScrollView?.isDragging == true || enclosingScrollView?.isDecelerating == true {
                failPending(horizontal: true)
                return
            }
            if abs(dx) >= Self.horizontalFailThreshold && abs(dx) >= abs(dy) {
                failPending(horizontal: true)
                return
            }
            if dy >= Self.downwardFailThreshold {
                failPending(horizontal: false)
                return
            }
            if up >= Self.upwardDragThreshold && up >= Self.upwardConeSlope * abs(dx) {
                cancelTimer()
                guard permitsStart?() != false else {
                    failPending(horizontal: false)
                    return
                }
                mode = .scrub
                state = .began
                onScrubBegan?(point)
                return
            }
            if dist >= Self.tapMaxTravel {
                failPending(horizontal: false)
                return
            }
        case .scrub:
            if permitsStart?() == false {
                cancelTracking()
                return
            }
            state = .changed
            onScrubChanged?(point)
        case .idle, .finished:
            break
        }
    }

    private func endTracking(at point: CGPoint, timestamp: TimeInterval) {
        cancelTimer()
        lastPoint = point
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        maxTravel = max(maxTravel, hypot(dx, dy))

        switch mode {
        case .pending:
            let elapsed = max(0, timestamp - startTimestamp)
            mode = .finished
            if !didFailHorizontal && elapsed < Self.holdDuration && maxTravel < Self.tapMaxTravel && permitsStart?() != false {
                state = .recognized
                onTap?()
            } else {
                state = .failed
            }
        case .scrub:
            mode = .finished
            state = .ended
            onScrubEnded?(point)
        case .idle, .finished:
            break
        }
        activeTouch = nil
    }

    private func failPending(horizontal: Bool) {
        cancelTimer()
        if horizontal { didFailHorizontal = true }
        didFailInCurrentStroke = true
        mode = .finished
        state = .failed
    }

    private func cancelTracking() {
        cancelTimer()
        let wasScrubbing = (mode == .scrub)
        mode = .finished
        activeTouch = nil
        state = wasScrubbing ? .cancelled : .failed
        if wasScrubbing {
            onScrubCancelled?()
        }
    }

    private func handleSecondTouch() {
        cancelTimer()
        let wasScrubbing = (mode == .scrub)
        mode = .finished
        activeTouch = nil
        state = wasScrubbing ? .cancelled : .failed
        if wasScrubbing {
            onScrubCancelled?()
        }
    }

    // MARK: - Test seams (same state machine as UIKit touches)

    public func simulateTouchBegan(at point: CGPoint, timestamp: TimeInterval) {
        reset()
        beginTracking(at: point, timestamp: timestamp)
    }

    public func simulateTouchMoved(to point: CGPoint, timestamp: TimeInterval) {
        moveTracking(to: point, timestamp: timestamp)
    }

    public func simulateTouchEnded(at point: CGPoint, timestamp: TimeInterval) {
        endTracking(at: point, timestamp: timestamp)
    }

    public func simulateTouchCancelled() {
        cancelTracking()
    }

    public func simulateSecondTouch() {
        handleSecondTouch()
    }

    // MARK: - UIGestureRecognizerDelegate

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        guard gestureRecognizer === self else { return false }
        if let scroll = enclosingScrollView, otherGestureRecognizer === scroll.panGestureRecognizer {
            return true
        }
        if let exclusion = largeContentViewerExclusionRecognizer, otherGestureRecognizer === exclusion {
            return true
        }
        return false
    }

    public func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer,
        shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer
    ) -> Bool {
        false
    }
}
#endif
