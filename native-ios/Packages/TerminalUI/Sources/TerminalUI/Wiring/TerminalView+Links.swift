#if os(iOS)
import TerminalCore
import UIKit

/// Key for the headless-Catalyst keyboard-focus test seam. A view that is
/// not in a window can never take first responder, so `TapToMoveTests` sets
/// the focus it wants to exercise through this associated object.
private var keyboardFocusedForTestingKey: UInt8 = 0

/// NR-49a items 5 and 6: tap a link to open it, long-press a link to
/// select it (the edit menu then carries the link actions), underlines.
extension TerminalView {
    /// Test seam: overrides `isFirstResponder` for the tap-to-move tests.
    /// `nil` (the default) reads the real responder state.
    var isKeyboardFocusedForTesting: Bool? {
        get { objc_getAssociatedObject(self, &keyboardFocusedForTestingKey) as? Bool }
        set {
            if let newValue {
                objc_setAssociatedObject(self, &keyboardFocusedForTestingKey, newValue,
                                         .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            } else {
                objc_setAssociatedObject(self, &keyboardFocusedForTestingKey, nil,
                                         .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }
    /// The session a "Preview via SSH" link action runs through.
    public var linkSourceID: String {
        get { wiring.linkSourceID }
        set { wiring.linkSourceID = newValue }
    }

    /// Whether that session can preview now; "Preview via SSH" reports
    /// `.sourceUnavailable` otherwise.
    public var isLinkSourceAvailable: () -> Bool {
        get { wiring.isLinkSourceAvailable }
        set { wiring.isLinkSourceAvailable = newValue }
    }

    /// Link results the app acts on: preview, show in Files, unavailable.
    /// Opening in the browser and copying are done by the view.
    public var onLinkAction: ((TerminalLinkActionResult) -> Void)? {
        get { wiring.onLinkAction }
        set { wiring.onLinkAction = newValue }
    }

    /// File links with their path as printed, line range, directory hint and confidence (#958 PR C). When set,
    /// every file link goes here instead of `onLinkAction`; when nil, absolute and home paths still reach
    /// `onLinkAction` as `.showInFiles`, and relative paths are not routed (nothing could resolve them).
    public var onStructuredLinkAction: ((TerminalFileLinkRequest) -> Void)? {
        get { wiring.onStructuredLinkAction }
        set { wiring.onStructuredLinkAction = newValue }
    }

    // MARK: Hit testing

    /// The cell under a point of this view, in absolute rows.
    func cell(atViewPoint point: CGPoint) -> CellPos {
        controller.selection.viewportTopRow = terminal.scrollbar().offset
        return controller.selection.cell(at: gridPoint(point))
    }

    func link(atViewPoint point: CGPoint) -> TerminalLink? {
        TerminalBufferLinks.link(at: cell(atViewPoint: point), in: terminal)
    }

    /// The link the selection covers exactly, if any.
    func selectedLink() -> TerminalLink? {
        guard let range = controller.selection.range.map(LinkSelection.ordered),
              let link = TerminalBufferLinks.link(at: range.start, in: terminal),
              LinkSelection.range(of: link, cols: terminal.cols) == range
        else { return nil }
        return link
    }

    // MARK: Gestures

    @objc func singleTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        handleSingleTap(at: recognizer.location(in: self))
    }

    @objc func longPressedWithLinks(_ recognizer: UILongPressGestureRecognizer) {
        selectionPressChanged(recognizer.state, at: recognizer.location(in: self))
    }

    /// Whether a tap may plan a cursor move (P2-2): the keyboard is up, no
    /// selection / mouse reporting / alt screen / IME composition, the view
    /// follows the bottom with the cursor inside the window, and the cursor
    /// is visible (DECTCEM).
    var tapCanPlanCursorMove: Bool {
        (isKeyboardFocusedForTesting ?? isFirstResponder)
            && !controller.hasSelection
            && !controller.reportsMouseClicks
            && !terminal.isAltScreen
            && controller.composer.markedRange == nil
            && controller.follow.isFollowing
            && terminal.cursorVisibleMode
            && cursorIsInsideViewportWindow
    }

    private var cursorIsInsideViewportWindow: Bool {
        let row = terminal.cursorScreenRow - terminal.scrollbar().offset
        return row >= controller.windowShiftRows
            && row < controller.windowShiftRows + controller.shownRows
    }

    /// The cursor steps a tap plans (positive right, negative left), or nil
    /// when the tap is outside the editable region or a no-op.
    func plannedCursorDeltaForTap(at point: CGPoint) -> Int? {
        guard tapCanPlanCursorMove else { return nil }
        return PromptClickPlanner.cursorSteps(forTapAt: cell(atViewPoint: point), in: terminal)
    }

    /// Whether a single tap on `link` opens it: a `.high` link the app can act on. A `.low` file link (an
    /// extensionless path, a bare directory) and a relative path with no structured handler fall through to the
    /// touch policy (F6).
    func singleTapOpens(_ link: TerminalLink) -> Bool {
        guard link.activation != nil, link.opensOnSingleTap else { return false }
        guard let target = link.fileTarget else { return true }
        return wiring.onStructuredLinkAction != nil || !target.isRelative
    }

    /// A confirmed tap: on the active prompt it moves the cursor; otherwise a
    /// tap on a high-confidence link opens it, and else the touch policy
    /// (dismiss the selection, report a click, raise the keyboard).
    func handleSingleTap(at point: CGPoint) {
        reevaluatePresence()
        controller.reportFocusIn()
        if tapCanPlanCursorMove {
            let target = cell(atViewPoint: point)
            if PromptClickPlanner.editableRegionContains(target, in: terminal) {
                if let delta = PromptClickPlanner.cursorSteps(forTapAt: target, in: terminal) {
                    if controller.sendCursorSteps(horizontal: delta, vertical: 0) {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                }
                return
            }
        }
        if !controller.hasSelection, let link = link(atViewPoint: point), singleTapOpens(link) {
            performLinkAction(.open, on: link)
            return
        }
        for action in TouchPolicy.onTap(.touch, hasSelection: controller.hasSelection,
                                        reportsMouse: controller.reportsMouseClicks) {
            perform(action, at: point)
        }
    }

    /// Long press on a link selects the whole link (so the menu offers
    /// the link actions); elsewhere it selects the word.
    /// A completed hold, used by host fixtures and the installed recognizer.
    func handleLongPress(at point: CGPoint) {
        selectionPressChanged(.began, at: point)
        selectionPressChanged(.ended, at: point)
    }

    // MARK: Actions

    /// Runs a link action on `link` (default: the selected link).
    func performLinkAction(_ action: TerminalLinkAction, on link: TerminalLink? = nil) {
        guard let link = link ?? selectedLink() else { return }
        let invocation = TerminalLinkInvocation(link: link, sourceID: wiring.linkSourceID)
        let services = services
        let result = invocation.execute(action, isSourceAvailable: wiring.isLinkSourceAvailable,
                                        copy: { services.writePasteboard($0) })
        switch result {
        case let .openExternally(url):
            services.openURL(url)
        case .copied:
            break
        case .showInFiles:
            if let target = link.fileTarget, let structured = wiring.onStructuredLinkAction {
                structured(action == .showInFiles ? .showInFiles(target) : .open(target))
            } else if link.fileTarget?.isRelative != true {
                wiring.onLinkAction?(result)
            }
        case .preview, .sourceUnavailable, .unavailable:
            wiring.onLinkAction?(result)
        }
        if controller.hasSelection { perform(.clearSelection, at: .zero) }
    }

    // MARK: Underlines

    /// Finds the URL links around the viewport now (tests, layout) instead of
    /// after the scan delay.
    func refreshLinkUnderlines() {
        linkUnderlines.scanTimer?()
        linkUnderlines.scanTimer = nil
        linkScanPendingSince = nil
        linkUnderlines.scanCount += 1
        // Only the window's rows are on screen; the frames below map them
        // through `viewRect`, so the shift is applied once (TF-239 §1.4.5).
        let top = terminal.scrollbar().offset + controller.windowShiftRows
        let last = top + controller.shownRows
        let rows = max(top - 1, 0) ... last
        // URLs only: file paths (the prompt's directory too) stay links for
        // long press and the menu but are not underlined, and the scan never
        // runs the file grammar (F6: it costs main-thread time on every scan).
        let links = TerminalBufferLinks.urlLinks(inRows: rows, in: terminal)
        linkUnderlines.ranges = TerminalBufferLinks.decorationRanges(of: links, inRows: rows, in: terminal)
        layoutLinkUnderlines()
    }

    /// Coalesces link scans: at most one per `scanDelay` while output
    /// continues; repositioning is immediate.
    ///
    /// A scan reads every cell around the viewport and runs the link
    /// detector on it: milliseconds on the main thread. On a 120 ms timer
    /// re-armed by every scroll step it held a frame every ~140 ms of a
    /// fling (NR-HITCH, #590). So no scan runs while a finger or its fling
    /// moves the view; the underlines found move with the rows, and the
    /// scan runs once the scroll ends (`userScrollEnded`).
    ///
    /// #979 PW-B (P2-3b): while output streams (two chunks within
    /// `streamingScanDelay`), an output-driven scan waits for a 400 ms quiet
    /// edge, at most `streamingMaxWait` after it was first asked for, instead
    /// of running every 120 ms. Scroll-stop, taps and layout keep 120 ms.
    func scheduleLinkScan() {
        layoutLinkUnderlines()
        if controller.follow.isUserScrolling {
            cancelLinkScan()
            return
        }
        let now = renderHoldClock()
        let streaming = linkScanFromOutput && lastOutputAt - outputBeforeLastAt < LinkUnderlineView.streamingScanDelay
        if streaming {
            let since = linkScanPendingSince ?? now
            let delay = max(0, min(LinkUnderlineView.streamingScanDelay, since + LinkUnderlineView.streamingMaxWait - now))
            linkUnderlines.scanTimer?()
            linkScanPendingSince = since
            armLinkScan(after: delay)
            return
        }
        guard linkUnderlines.scanTimer == nil else { return }
        linkScanPendingSince = now
        armLinkScan(after: LinkUnderlineView.scanDelay)
    }

    private func armLinkScan(after delay: TimeInterval) {
        linkUnderlines.scanTimer = linkScanScheduler(delay) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.linkUnderlines.scanTimer = nil
                if self.controller.follow.isUserScrolling {
                    self.linkScanPendingSince = nil
                } else {
                    self.refreshLinkUnderlines()
                }
            }
        }
    }

    /// Drops a scan that has not run yet.
    func cancelLinkScan() {
        linkUnderlines.scanTimer?()
        linkUnderlines.scanTimer = nil
        linkScanPendingSince = nil
    }

    /// Whether a cell lies inside a link's buffer span (end exclusive).
    static func link(_ link: TerminalLink, covers cell: CellPos) -> Bool {
        guard let start = link.bufferStart, let end = link.bufferEnd else { return false }
        return (start.row, start.col) <= (cell.row, cell.col) && (cell.row, cell.col) < (end.row, end.col)
    }

    func layoutLinkUnderlines() {
        linkUnderlines.frame = bounds
        guard !linkUnderlines.ranges.isEmpty else {
            if !linkUnderlines.underlineRects.isEmpty { linkUnderlines.show([], color: .clear) }
            return
        }
        let top = terminal.scrollbar().offset
        let cell = controller.cellSize
        let scale = CGFloat(controller.scale)
        let metrics = renderer.fonts.metrics
        let thickness = max(CGFloat(metrics.underlineThickness) / scale, 1 / scale)
        let lineY = CGFloat(metrics.underlineY) / scale
        let rects: [CGRect] = linkUnderlines.ranges.compactMap { range in
            let row = range.start.row - top
            guard row >= -1, row <= terminal.rows else { return nil }
            let grid = CGRect(x: CGFloat(range.start.col) * cell.width, y: CGFloat(row) * cell.height + lineY,
                              width: CGFloat(range.end.col - range.start.col) * cell.width, height: thickness)
            return viewRect(grid)
        }
        linkUnderlines.show(rects, color: UIColor(argb: theme.foreground).withAlphaComponent(0.6))
    }
}
#endif
