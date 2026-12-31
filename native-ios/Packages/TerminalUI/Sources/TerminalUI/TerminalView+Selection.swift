#if os(iOS)
import Metal
import QuartzCore
import ShinL10n
import TerminalCore
import TerminalRenderer
import UIKit

extension TerminalView {
    var canBeginCanvasSelection: Bool {
        !trackpad.floatingActive && controller.composer.markedRange == nil
    }

    var canvasSelectionHeld: Bool { heldSelectionPoint != nil }

    func selectionPressChanged(_ state: UIGestureRecognizer.State, at point: CGPoint) {
        switch state {
        case .began:
            guard canBeginCanvasSelection else { return }
            beginCanvasSelection(at: point)
            let cell = cell(atViewPoint: point)
            let linkRange = link(atViewPoint: point).flatMap { LinkSelection.range(of: $0, cols: terminal.cols) }
            let range = linkRange ?? SelectionTapGestures.wordRange(in: terminal, at: cell)
            pressAnchor = range ?? SelectionRange(start: cell, end: cell)
            pressAnchorStart = pressAnchor.flatMap { try? terminal.track(col: $0.start.col, row: $0.start.row) }
            pressAnchorEnd = pressAnchor.flatMap { try? terminal.track(col: $0.end.col, row: $0.end.row) }
            controller.setSelection(range)
            UISelectionFeedbackGenerator().selectionChanged()
            updateHandles()
            scheduleFrame()
        case .changed:
            guard canvasSelectionHeld else { return }
            updateCanvasSelection(at: point)
        case .ended:
            guard canvasSelectionHeld else { return }
            finishCanvasSelection()
            presentEditMenu(at: point)
        case .cancelled, .failed:
            cancelCanvasSelectionDrag()
        default:
            break
        }
    }

    @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let view = recognizer.view as? SelectionHandleView else { return }
        handleSelectionDragChanged(recognizer.state, handle: view.handle, at: recognizer.location(in: self))
    }

    func handleSelectionDragChanged(_ state: UIGestureRecognizer.State, handle: SelectionHandle, at location: CGPoint) {
        switch state {
        case .began:
            guard canBeginCanvasSelection, controller.hasSelection else { return }
            beginCanvasSelection(at: location)
            heldHandle = handle
            let anchor = controller.selection.handleAnchor(handle).map(viewRect(point:)) ?? location
            handleGrabOffset = CGPoint(x: anchor.x - location.x, y: anchor.y - location.y)
            handleRowNudge = (handle == .start ? 0.5 : -0.5) * controller.cellSize.height
        case .changed:
            guard canvasSelectionHeld, heldHandle != nil else { return }
            updateCanvasSelection(at: location)
        case .ended:
            guard canvasSelectionHeld, heldHandle != nil else { return }
            finishCanvasSelection()
            presentEditMenu()
        case .cancelled, .failed:
            cancelCanvasSelectionDrag()
        default: break
        }
    }

    private func beginCanvasSelection(at point: CGPoint) {
        finishCanvasSelection()
        editMenu?.dismissMenu()
        lastEditMenuSourcePoint = nil
        touchScroller.reset()
        stopScrollFrames()
        endReplayDrainForUserDrag()
        heldSelectionPoint = point
        if let range = terminal.selection {
            previousSelectionStart = try? terminal.track(col: range.start.col, row: range.start.row)
            previousSelectionEnd = try? terminal.track(col: range.end.col, row: range.end.row)
            previousSelectionRectangle = range.rectangle
        }
        if window != nil {
            loupeSession = UITextLoupeSession.begin(at: point, fromSelectionWidgetView: nil, in: self)
        }
    }

    func updateCanvasSelection(at point: CGPoint) {
        guard canBeginCanvasSelection else { cancelCanvasSelectionDrag(); return }
        heldSelectionPoint = point
        if let held = heldHandle {
            let target = CGPoint(x: point.x + handleGrabOffset.x,
                                 y: point.y + handleGrabOffset.y + handleRowNudge)
            heldHandle = controller.dragHandle(held, to: gridPoint(target))
        } else if let anchor = pressAnchor,
                  let start = pressAnchorStart?.position, let end = pressAnchorEnd?.position {
            let visiblePoint = CGPoint(x: point.x, y: min(max(point.y, bounds.minY), max(bounds.minY, bounds.maxY - 1)))
            let cell = cell(atViewPoint: visiblePoint)
            let info = terminal.cellAt(col: cell.col, row: cell.row)
            let leading = CellPos(col: max(0, cell.col - (info?.width == 0 ? 1 : 0)), row: cell.row)
            let trailing = CellPos(col: min(terminal.cols - 1, cell.col + (info?.width == 2 ? 1 : 0)), row: cell.row)
            let first = SelectionModel.less(leading, start) ? leading : start
            let last = SelectionModel.less(end, trailing) ? trailing : end
            controller.setSelection(SelectionRange(start: first, end: last, rectangle: anchor.rectangle))
        } else {
            cancelCanvasSelectionDrag()
            return
        }
        updateHandles()
        scheduleFrame()
        loupeSession?.move(to: point, withCaretRect: .null, trackingCaret: false)
        if selectionEdgeRequest(at: point) != 0 {
            startScrollFrames()
        } else {
            selectionEdgeTime = nil
            stopScrollFrames()
        }
    }

    func selectionEdgeRequest(at point: CGPoint) -> Int {
        guard !terminal.isAltScreen || terminal.scrollbackRows > 0 else { return 0 }
        let geometry = controller.scrollGeometry
        return SelectionHandleScroll.edgeBandRequest(pointY: Double(point.y - bounds.minY),
             viewportHeight: Double(bounds.height), viewportTopRow: geometry.topRow(forOffset: Double(scrollView.contentOffset.y)).row,
             maxTopRow: geometry.maxTopRow, cellHeight: geometry.rowHeight)
    }

    func stepSelectionScroll(_ tick: FrameTick) -> Bool {
        guard let point = heldSelectionPoint else { return false }
        let request = selectionEdgeRequest(at: point)
        guard request != 0 else { return false }
        // Scale by elapsed time: the same rows/sec on 60 and 120 Hz displays.
        if let last = selectionEdgeTime, tick.timestamp - last < 1.0 / 20 { return true }
        selectionEdgeTime = tick.timestamp
        let geometry = controller.scrollGeometry
        let top = geometry.topRow(forOffset: Double(scrollView.contentOffset.y)).row
        controller.follow.didScrollToTop()
        setOffset(CGFloat(geometry.offset(forTopRow: top + request)))
        updateCanvasSelection(at: point)
        return selectionEdgeRequest(at: point) != 0
    }

    private func finishCanvasSelection() {
        if canvasSelectionHeld { stopScrollFrames() }
        heldSelectionPoint = nil
        heldHandle = nil
        pressAnchor = nil
        pressAnchorStart?.close()
        pressAnchorEnd?.close()
        pressAnchorStart = nil
        pressAnchorEnd = nil
        selectionEdgeTime = nil
        previousSelectionStart?.close()
        previousSelectionEnd?.close()
        previousSelectionStart = nil
        previousSelectionEnd = nil
        loupeSession?.invalidate()
        loupeSession = nil
    }

    func cancelCanvasSelectionDrag() {
        guard canvasSelectionHeld else {
            finishCanvasSelection()
            return
        }
        let restored: SelectionRange?
        if previousSelectionStart?.alternate == terminal.isAltScreen,
           let start = previousSelectionStart?.position, let end = previousSelectionEnd?.position {
            restored = SelectionRange(start: start, end: end, rectangle: previousSelectionRectangle)
        } else {
            restored = nil
        }
        finishCanvasSelection()
        controller.setSelection(restored)
        updateHandles()
        scheduleFrame()
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil { cancelCanvasSelectionDrag() }
        super.willMove(toWindow: newWindow)
    }

    public func coordinateInteractivePop(with recognizer: UIGestureRecognizer?) {
        guard interactivePopRecognizer !== recognizer else { return }
        interactivePopRecognizer = recognizer
        if let recognizer {
            scrollView.panGestureRecognizer.require(toFail: recognizer)
            scrollPan.require(toFail: recognizer)
        }
    }

    public func setInteractiveTransitionFrozen(_ frozen: Bool) {
        controller.setInteractiveTransitionFrozen(frozen)
    }

    /// Reveals an existing command-output range selected by the page.
    public func revealSelection(_ range: SelectionRange) {
        controller.setSelection(range)
        let geometry = controller.scrollGeometry
        let row = geometry.topRow(forOffset: Double(scrollView.contentOffset.y)).row
        if range.start.row < row || range.start.row >= row + geometry.visibleRows {
            controller.follow.didScrollToTop()
            setOffset(CGFloat(geometry.offset(forTopRow: range.start.row)))
        }
        updateHandles()
        scheduleFrame()
    }

    func viewRect(point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + CGFloat(currentInsets.left), y: point.y + contentOriginY)
    }

    /// Opens the edit menu over the selection. Without a selection it opens at `point` (a long press on blank
    /// space, F1 #751) with Paste and Select All; with neither there is nothing to anchor it to.
    func presentEditMenu(at point: CGPoint? = nil) {
        guard let editMenu else { return }
        let source: CGPoint
        if let rect = controller.selection.highlightRects().map(viewRect).first(where: { $0.intersects(bounds) }) {
            source = CGPoint(x: rect.midX, y: rect.minY)
        } else if let point {
            source = point
        } else {
            return
        }
        lastEditMenuSourcePoint = source
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: source))
    }

    public override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)): return controller.hasSelection
        case #selector(paste(_:)): return canPaste
        case #selector(selectAll(_:)): return true
        default: return false
        }
    }

    public override func copy(_ sender: Any?) {
        guard let text = controller.copySelectionForPasteboard() else { return }
        services.writePasteboard(text)
        perform(.clearSelection, at: .zero)
    }

    /// Edit menu and ⌘V: through the paste confirmation (NR-49a item 4).
    public override func paste(_ sender: Any?) {
        pasteFromPasteboard()
    }

    public override func selectAll(_ sender: Any?) {
        controller.selectAll()
        updateHandles()
        scheduleFrame()
        presentEditMenu()
    }

    // MARK: Selection menu (NR-49a items 1-3, 5)

    /// The edit menu for the current selection: `SelectionMenu`'s items,
    /// with the link actions in place of "Open" when the selection is a link.
    func selectionEditMenu() -> UIMenu {
        let range = controller.selection.range
        let link = selectedLink()
        let context = SelectionMenuContext(
            hasSelection: range != nil,
            selectionIsMultiRow: range.map { $0.start.row != $0.end.row } ?? false,
            clipboardHasText: canPaste,
            hasLink: link != nil)
        let children: [UIMenuElement] = SelectionMenu.items(for: context).map { item in
            if item == .open, let link {
                let links = TerminalLinkMenuBuilder.uiMenu(link: link) { [weak self] action in
                    self?.performLinkAction(action, on: link)
                }
                return UIMenu(title: "", options: .displayInline, children: links.children)
            }
            return UIAction(title: item.title) { [weak self] _ in self?.performSelectionMenuItem(item) }
        }
        return UIMenu(title: "", children: children + (extraEditMenuBuilder?(context) ?? []))
    }

    func performSelectionMenuItem(_ item: SelectionMenuItem) {
        switch item {
        case .copy:
            copy(nil)
        case .copyAsOneLine:
            guard let text = controller.copySelectionForPasteboard() else { return }
            services.writePasteboard(CanvasCopy.joinRows(text))
            perform(.clearSelection, at: .zero)
        case .selectAll:
            selectAll(nil)
        case .paste:
            pasteFromPasteboard()
        case .open:
            performLinkAction(.open)
        case .cleanUpAndCopy:
            presentCleanUpPanel()
        }
    }

    /// Clean Up & Copy: the NR-17 panel as a sheet; copying from it ends
    /// the selection.
    func presentCleanUpPanel() {
        guard let text = controller.copySelection() else { return }
        editMenu?.dismissMenu()
        // #776 P2: the draft starts from the #772 agent reflow (the same text Copy uses); `source` stays raw so
        // Restore original still returns the exact rows.
        let reflowed = controller.copySelectionForPasteboard()
        let panel = CleanUpCopyPanelViewController(source: text, reflowed: reflowed, theme: chromeTheme)
        let services = services
        panel.clipboardWriter = { services.writePasteboard($0); return true }
        let navigation = UINavigationController(rootViewController: panel)
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        panel.onCancel = { [weak navigation] in navigation?.dismiss(animated: true) }
        panel.onDidCopy = { [weak self, weak navigation] in
            navigation?.dismiss(animated: true)
            self?.perform(.clearSelection, at: .zero)
        }
        services.present(navigation, self)
    }
}

// MARK: - UIEditMenuInteractionDelegate

extension TerminalView: UIEditMenuInteractionDelegate {
    public func editMenuInteraction(_ interaction: UIEditMenuInteraction,
                                    targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        let rect = controller.selection.highlightRects().reduce(CGRect.null) { $0.union(viewRect($1)) }.intersection(bounds)
        if !rect.isNull { return rect }
        // No selection: the menu belongs to the finger that asked for it, else to the cursor.
        if let point = lastEditMenuSourcePoint { return CGRect(x: point.x, y: point.y, width: 1, height: 1) }
        return caretRectInView()
    }

    /// The system edit menu (U-2) with the terminal's own items instead
    /// of the suggested ones.
    public func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                                    suggestedActions: [UIMenuElement]) -> UIMenu? {
        selectionEditMenu()
    }
}

/// A selection handle: a 44 pt touch target drawing a thin bar with a knob
/// at the selection edge (start: knob above, end: knob below).
final class SelectionHandleView: UIView {
    let handle: SelectionHandle
    /// The selection edge inside this view's bounds.
    var anchor: CGPoint = .zero {
        didSet { setNeedsDisplay() }
    }

    init(handle: SelectionHandle) {
        self.handle = handle
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isAccessibilityElement = true
        accessibilityLabel = handle == .start ? L10n.TerminalKit.selectionStart : L10n.TerminalKit.selectionEnd
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.setFillColor(tintColor.cgColor)
        let bar: CGFloat = 2, knob: CGFloat = 10
        let lineHeight: CGFloat = min(20, bounds.height / 2)
        switch handle {
        case .start:
            context.fill(CGRect(x: anchor.x - bar / 2, y: anchor.y, width: bar, height: lineHeight))
            context.fillEllipse(in: CGRect(x: anchor.x - knob / 2, y: anchor.y - knob, width: knob, height: knob))
        case .end:
            context.fill(CGRect(x: anchor.x - bar / 2, y: anchor.y - lineHeight, width: bar, height: lineHeight))
            context.fillEllipse(in: CGRect(x: anchor.x - knob / 2, y: anchor.y, width: knob, height: knob))
        }
    }
}
#endif
