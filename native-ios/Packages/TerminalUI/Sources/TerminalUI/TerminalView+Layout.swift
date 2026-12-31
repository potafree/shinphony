#if os(iOS)
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import UIKit

extension TerminalView {
    // MARK: Layout

    public override func layoutSubviews() {
        super.layoutSubviews()
        // Remember that the view has been shown, so a later `window == nil`
        // means it was pushed off-screen rather than never attached
        // (headless host tests) (TF-239 §1.4.6).
        if window != nil { hasBeenInWindow = true }
        // #979 PW-B: presence first (events may have been missed), then do
        // nothing unless geometry, presence or the renderer changed: an
        // unchanged layout runs no overlay update, link scan or frame.
        let presence = reevaluatePresence()
        let frozen = frozenOverride ?? presence.gridFrozen
        let key = TerminalLayoutKey(
            bounds: bounds.size, safeArea: safeAreaInsets, windowSize: window?.bounds.size ?? .zero,
            hint: unobstructedHeightHint, scale: deviceScale, cellSize: controller.cellSize,
            isAltScreen: terminal.isAltScreen, frozen: frozen, policy: controller.occlusionPolicy,
            generation: layoutGeneration)
        guard key != lastLayoutKey else { return }
        lastLayoutKey = key
        layoutPassCount += 1
        let scale = deviceScale
        // SP-16 item 4: keep the grid off the screen edges; the inset
        // follows the safe area (landscape notch) with an 8 pt minimum.
        let insets = TerminalContentInsets.followingSafeArea(
            safeLeft: Double(safeAreaInsets.left), safeRight: Double(safeAreaInsets.right))
        currentInsets = insets
        let gridSize = insets.gridSize(in: bounds.size)
        let rowHeight = controller.cellSize.height
        var resized = false
        // The grid latch (TF-239 §1.4.2): the grid key includes the owning
        // window's size, so a keyboard height change keeps it and a real
        // window resize (Stage Manager, Split View) resets it. P1-3's hint
        // gives the full height while the keyboard is up.
        let hintRows = unobstructedHeightHint.map {
            max(1, Int((Double(max($0 - CGFloat(insets.verticalTotal), 0)) * Double(scale)
                        / Double(controller.cellPixelHeight)).rounded(.down)))
        }
        // The very first layout has no earlier remote session to replay; only
        // a later resize can trigger a `SIGWINCH` transcript replay (TF-236).
        let hadReportedGrid = controller.reportedGrid != nil
        // The system keyboard animates `keyboardLayoutGuide` over ~350 ms and
        // drives `layoutSubviews` inside that animation transaction. Fitting
        // the grid and moving the frames must not animate: `drawableSize`
        // snaps on frame 0, so an animated `metalView.frame`/`scrollView`
        // would stretch and scroll the terminal (TF-234).
        UIView.performWithoutAnimation {
            withScrollCallbacksSuppressed {
                // Lay the grid and the content out, THEN size the scroll
                // view: `setFrame:` clamps `contentOffset` against the old
                // content size and would fire a spurious
                // `scrollViewDidScroll` that pushes libghostty into history
                // and drops following (TF-234).
                resized = controller.layout(viewSize: bounds.size, insets: insets,
                                            windowSize: window?.bounds.size ?? .zero,
                                            isFrozen: frozen, hintRows: hintRows)
                updateContentSize()
                scrollView.frame = bounds
                // One extra row so the in-row offset never exposes the edge.
                // Sized from the grid, not the view: the grid stays the same
                // while the keyboard opens or closes, so `drawableSize` does
                // too (TF-239 §1.4.4). One extra row for the in-row offset.
                metalView.frame = CGRect(x: CGFloat(insets.left), y: CGFloat(insets.top),
                                         width: gridSize.width,
                                         height: CGFloat(terminal.rows) * rowHeight + rowHeight)
                metalView.metalLayer.contentsScale = scale
                metalView.metalLayer.drawableSize = CGSize(width: metalView.bounds.width * scale,
                                                           height: metalView.bounds.height * scale)
                // A layer that had no size (no drawable) may have one now.
                renderLoop?.targetDidChange()
                if resized || controller.follow.isFollowing {
                    setOffset(CGFloat(controller.contentOffsetForCurrentViewport()))
                }
                updateOverlays()
            }
        }
        if resized, hadReportedGrid { replayDrain.lastResizeReportAt = renderHoldClock() }
        // SP-16 item 5: a view-size change that quantizes to the same
        // grid (mid-rotation layouts) still needs a full capture, or
        // the prompt row is not redrawn at the new drawable size until
        // the next output arrives.
        let viewSizeChanged = bounds.size != lastLayoutSize
        lastLayoutSize = bounds.size
        scheduleFrame(full: resized || viewSizeChanged)
    }

    /// Runs `body` without letting any scroll-view callback it triggers read
    /// as a user scroll. Re-entrant (layout nests content-size and offset
    /// changes).
    func withScrollCallbacksSuppressed(_ body: () -> Void) {
        scrollCallbackSuppressionDepth += 1
        defer { scrollCallbackSuppressionDepth -= 1 }
        body()
    }

    func updateContentSize() {
        let geometry = controller.scrollGeometry
        let height = CGFloat(geometry.maxOffset) + bounds.height
        let size = CGSize(width: bounds.width, height: max(height, bounds.height))
        if scrollView.contentSize != size {
            withScrollCallbacksSuppressed { scrollView.contentSize = size }
        }
        controller.contentLaidOut()
    }

    // MARK: Overlays (marked text, handles, link underlines)

    /// The one coordinate funnel (TF-239 §1.4.5): the y of the grid's origin
    /// in view points. It folds the viewport window's whole-row shift together
    /// with the sub-row offset, so every hit test and overlay goes through it.
    var contentOriginY: CGFloat {
        CGFloat(currentInsets.top) - (CGFloat(controller.windowShiftRows) * controller.cellSize.height + inRowOffset)
    }

    /// Grid point for a point in this view (insets removed, SP-16 item 4).
    func gridPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - CGFloat(currentInsets.left), y: point.y - contentOriginY)
    }

    func viewRect(_ gridRect: CGRect) -> CGRect {
        gridRect.offsetBy(dx: CGFloat(currentInsets.left), dy: contentOriginY)
    }

    func caretRectInView() -> CGRect {
        let caret = controller.caretRect()
        // Outside the ghostty viewport or the shifted window: no geometry, so
        // the IME anchors at the origin instead of a stale cell (TF-239 §1.4.5).
        guard !caret.isEmpty else { return .zero }
        return viewRect(caret)
    }

    func updateOverlays() {
        // Replay drain: no overlays, handles or link scans while the frame is
        // frozen; the release lays them out once.
        guard !replayDrain.isDraining else { return }
        // #979 PW-B: nothing is drawn under a full cover; lay out once it ends.
        guard appliedPresence?.renderEnabled ?? true else {
            overlaysDeferred = true
            return
        }
        overlayUpdateCount += 1
        updateMarkedText()
        updateHandles()
        scheduleLinkScan()
    }

    /// Marked (IME composing) text is drawn by the renderer in the
    /// terminal font on the grid baseline, at the cursor cell (NR-49a
    /// item 8); no UIKit overlay.
    func updateMarkedText() {
        let marked = controller.composer.markedText
        let caretRow = terminal.cursorScreenRow - terminal.scrollbar().offset
        let shift = controller.windowShiftRows
        let placement = marked.isEmpty || caretRow < shift || caretRow >= shift + controller.shownRows
            ? nil : MarkedTextPlacement(text: marked, col: terminal.cursorX, row: caretRow)
        guard wiring.lastMarked != .some(placement) else { return }
        wiring.lastMarked = .some(placement)
        if let draw = services.drawMarkedText {
            draw(placement?.text, placement?.col ?? 0, placement?.row ?? 0)
        } else {
            drawMarkedTextWithRenderer(placement)
        }
        scheduleFrame()
    }

    func updateHandles() {
        let gridSize = currentInsets.gridSize(in: bounds.size)
        let half = SelectionModel.handleHitSize / 2
        let safeMinX = Double(currentInsets.left) + half
        let safeMaxX = Double(currentInsets.left) + Double(gridSize.width) - half
        for view in [startHandle, endHandle] {
            let isHeld = view.gestureRecognizers?.contains {
                $0.state == .began || $0.state == .changed
            } ?? false
            guard let gridAnchor = controller.selection.handleAnchor(view.handle) else {
                // A crossed handle can move off-screen while this recognizer still owns the touch.
                if isHeld {
                    view.anchor = CGPoint(x: -view.bounds.width, y: -view.bounds.height)
                } else {
                    view.isHidden = true
                }
                continue
            }
            let anchor = viewRect(point: gridAnchor)
            guard (anchor.y >= bounds.minY && anchor.y <= bounds.maxY) || isHeld else {
                view.isHidden = true
                continue
            }
            let x = SelectionModel.safeClamp(Double(anchor.x), min: safeMinX, max: safeMaxX)
            let y = SelectionModel.safeClamp(Double(anchor.y), min: Double(bounds.minY) + half,
                                             max: Double(bounds.maxY) - half)
            let frame = CGRect(x: x - half, y: y - half, width: half * 2, height: half * 2)
            view.frame = frame
            view.anchor = CGPoint(x: anchor.x - frame.minX, y: anchor.y - frame.minY)
            view.isHidden = false
        }
    }
}
#endif
