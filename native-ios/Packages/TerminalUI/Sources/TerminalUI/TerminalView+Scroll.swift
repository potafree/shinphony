#if os(iOS)
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import UIKit

extension TerminalView {
    func setOffset(_ y: CGFloat, animated: Bool = false) {
        let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
        let target = CGPoint(x: 0, y: min(max(y, 0), maxY))
        guard scrollView.contentOffset != target else { return }
        if animated {
            scrollView.setContentOffset(target, animated: true)
        } else {
            withScrollCallbacksSuppressed { scrollView.setContentOffset(target, animated: false) }
        }
        applyScroll()
    }

    func applyScroll() {
        inRowOffset = CGFloat(controller.applyScroll(offset: Double(scrollView.contentOffset.y)))
        updateOverlays()
        scheduleFrame()
    }

    /// Trimming the scrollback renumbers rows while libghostty keeps
    /// showing the same ones, so the offset moves by the rows dropped
    /// before the smaller content size is set (NR-HITCH). The property
    /// setter keeps the scroll view's drag or deceleration going
    /// (`setContentOffset(_:animated:)` would stop it).
    func moveOffset(byRows rows: Int) {
        withScrollCallbacksSuppressed {
            scrollView.contentOffset.y += CGFloat(Double(rows) * controller.scrollGeometry.rowHeight)
        }
    }

    func setUpTouchScrolling() {
        controller.overscanRows = 1
        touchScroller.onScroll = { [weak self] events in
            guard let self else { return }
            self.controller.sendScrollEvents(events, at: self.scrollPoint)
        }
        scrollPan.addTarget(self, action: #selector(scrollPanned(_:)))
        scrollPan.maximumNumberOfTouches = 1
        scrollPan.delegate = self
        scrollPan.isEnabled = false
        scrollView.addGestureRecognizer(scrollPan)
        scrollTouch.addTarget(self, action: #selector(scrollTouched(_:)))
        scrollTouch.minimumPressDuration = 0
        scrollTouch.cancelsTouchesInView = false
        scrollTouch.delegate = self
        scrollTouch.isEnabled = false
        scrollView.addGestureRecognizer(scrollTouch)
        frameClock.stepScroll = { [weak self] tick in self?.stepScroll(tick) ?? false }
    }

    func updateScrollRoute() {
        let route = controller.scrollRoute
        guard route != scrollRoute else { return }
        scrollRoute = route
        cancelCanvasSelectionDrag()
        touchScroller.reset()
        stopScrollFrames()
        let ownsGesture = route != .scrollback
        scrollPan.isEnabled = ownsGesture
        scrollTouch.isEnabled = ownsGesture
        scrollView.isScrollEnabled = !ownsGesture
    }

    @objc func scrollTouched(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        scrollPoint = gridPoint(recognizer.location(in: self))
        touchScroller.touchDown(at: CACurrentMediaTime())
    }

    @objc func scrollPanned(_ recognizer: UIPanGestureRecognizer) {
        guard !canvasSelectionHeld else { return }
        scrollPoint = gridPoint(recognizer.location(in: self))
        switch recognizer.state {
        case .began:
            controller.reportFocusIn()
            endReplayDrainForUserDrag()
            touchScroller.lineHeight = Double(controller.cellSize.height)
            touchScroller.touchDown(at: CACurrentMediaTime())
            touchScroller.dragChanged(translationY: Double(recognizer.translation(in: self).y))
        case .changed:
            touchScroller.dragChanged(translationY: Double(recognizer.translation(in: self).y))
        case .ended:
            touchScroller.dragEnded(velocityY: Double(recognizer.velocity(in: self).y), at: CACurrentMediaTime())
        case .cancelled, .failed:
            touchScroller.dragEnded(velocityY: 0, at: CACurrentMediaTime())
        default:
            return
        }
        startScrollFrames()
    }

    func startScrollFrames() {
        frameClock.startScrolling()
    }

    func stopScrollFrames() {
        frameClock.stopScrolling()
    }

    /// First step of each frame-clock tick; returns whether it needs more.
    func stepScroll(_ tick: FrameTick) -> Bool {
        if canvasSelectionHeld { return stepSelectionScroll(tick) }
        touchScroller.frame(at: tick.timestamp)
        let dragging = scrollPan.state == .began || scrollPan.state == .changed
        return dragging || touchScroller.needsFrames
    }
}

extension TerminalView: UIGestureRecognizerDelegate {
    public override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === longPress || gestureRecognizer.view is SelectionHandleView {
            return canBeginCanvasSelection
        }
        return true
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === longPress {
            return other === scrollView.panGestureRecognizer || other === scrollPan
        }
        return gestureRecognizer.view is SelectionHandleView && other === interactivePopRecognizer
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === longPress && other === interactivePopRecognizer
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                                  shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer === scrollTouch || other === scrollTouch
    }
}

// MARK: - UIScrollViewDelegate

extension TerminalView: UIScrollViewDelegate {
    /// UIKit mutates `contentOffset` for reasons that are not a scroll: a
    /// navigation push, the keyboard/IME height transition, or
    /// `scrollRectToVisible` (TF-236). Those must not drag `libghostty` away
    /// from where it is; only a finger/fling or a status-bar tap may move the
    /// terminal. A user scroll is told apart by the tracking/dragging/
    /// decelerating state (never true for a programmatic jump).
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard scrollCallbackSuppressionDepth == 0 else { return }
        let isUserDriven = controller.follow.isUserScrolling || scrollView.isDragging
            || scrollView.isDecelerating || scrollView.isTracking || scrollingToTop
        guard isUserDriven else {
            let maxY = max(scrollView.contentSize.height - scrollView.bounds.height, 0)
            if controller.follow.isFollowing {
                // Pinned to the bottom: a spontaneous jump must not scroll
                // libghostty into history. Snap the (bogus) offset back.
                if abs(scrollView.contentOffset.y - maxY) > 0.5 {
                    withScrollCallbacksSuppressed {
                        scrollView.contentOffset = CGPoint(x: 0, y: maxY)
                    }
                    controller.scrollToBottom()
                    inRowOffset = 0
                    updateOverlays()
                    scheduleFrame()
                }
                return
            }
            // Reading history: a spontaneous jump must not move the anchored
            // row either. Restore the offset that shows the terminal's
            // current viewport (plus its sub-row offset), clamped in range.
            let anchored = CGFloat(controller.contentOffsetForCurrentViewport()) + inRowOffset
            let clamped = min(max(anchored, 0), maxY)
            if abs(scrollView.contentOffset.y - clamped) > 0.5 {
                withScrollCallbacksSuppressed {
                    scrollView.contentOffset = CGPoint(x: 0, y: clamped)
                }
                applyScroll()
            }
            return
        }
        controller.follow.didScroll(offset: Double(scrollView.contentOffset.y))
        noteScrollSample()
        applyScroll()
        noteHistoryTop()
    }

    /// #898: a user-driven scroll reached the top of the scrollback. Debounced per drag: re-armed by the next
    /// drag (`scrollViewWillBeginDragging`).
    private func noteHistoryTop() {
        guard let onReachedHistoryTop, !historyTopFired, !controller.follow.isFollowing,
              !replayDrain.isDraining, !renderHoldActive, terminal.scrollbackRows > 0 else { return }
        let maxY = scrollView.contentSize.height - scrollView.bounds.height
        guard maxY > 1, scrollView.contentOffset.y <= 1 else { return }
        historyTopFired = true
        onReachedHistoryTop()
    }

    public func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        reevaluatePresence()
        lastScrollSample = nil
        scrollingToTop = false
        historyTopFired = false
        controller.reportFocusIn()
        endReplayDrainForUserDrag()
        controller.follow.userBeganDragging()
    }

    public func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                          targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        pendingTargetOffset = targetContentOffset.pointee.y
    }

    public func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        let action = controller.follow.userEndedDragging(
            offset: Double(scrollView.contentOffset.y), willDecelerate: decelerate,
            targetOffset: Double(pendingTargetOffset))
        settle(action)
        if !decelerate { userScrollEnded() }
    }

    public func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        settle(controller.follow.didEndDecelerating(offset: Double(scrollView.contentOffset.y)))
        userScrollEnded()
    }

    /// The finger and its fling are done: lay out output that arrived
    /// meanwhile and scan the rows now in view for links (NR-HITCH).
    func userScrollEnded() {
        layOutPendingOutput()
        scheduleLinkScan()
    }

    public func scrollViewShouldScrollToTop(_ scrollView: UIScrollView) -> Bool {
        scrollingToTop = true
        controller.follow.didScrollToTop()
        return true
    }

    public func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
        scrollingToTop = false
    }

    func settle(_ action: FollowAction) {
        guard action == .snapToBottom else { return }
        controller.scrollToBottom()
        updateContentSize()
        setOffset(CGFloat(controller.scrollGeometry.maxOffset))
    }
}
#endif
