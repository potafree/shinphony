#if os(iOS)
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import UIKit

extension TerminalView {
    /// Adds the ready marker once the loop has presented a frame. One
    /// poller at a time; the next submitted frame re-arms it on timeout.
    func markReadyWhenPresented(_ loop: RenderLoop, attempt: Int = 0) {
        guard !readyShown, attempt > 0 || !readyPolling else { return }
        if loop.committedFrames > 0 {
            readyShown = true
            readyPolling = false
            addSubview(readyMarker)
            return
        }
        guard attempt < 120 else {
            readyPolling = false
            return
        }
        readyPolling = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in
            self?.markReadyWhenPresented(loop, attempt: attempt + 1)
        }
    }

    // MARK: - Row accessibility (NR-20)

    /// Refreshes the per-row accessibility elements from the last
    /// capture's dirty rows. Called from `captureScheduledFrame` only,
    /// so a clean frame costs one signature comparison in the cache.
    func refreshRowAccessibility(dirtyBufferRows: Set<Int>) {
        // NR-20 round 2 (P2-1): with VoiceOver off this runs every
        // captured frame on the main thread, so it must do no row work
        // and no selectedText walk. Elements build lazily when
        // VoiceOver turns on (notification → full capture).
        guard outputAnnouncer.isVoiceOverRunning() else { return }
        // The window's whole-row shift rides `contentOriginY`; the sub-row
        // offset is folded into it, so the cache's `inRowOffset` is 0
        // (TF-239 §1.4.5).
        let shift = controller.windowShiftRows
        let shown = controller.shownRows
        let input = TerminalRowAccessibilityInput(
            viewportTopRow: terminal.scrollbar().offset,
            visibleRows: terminal.rows,
            cols: terminal.cols,
            cellWidth: Double(controller.cellSize.width),
            cellHeight: Double(controller.cellSize.height),
            originX: Double(currentInsets.left),
            originY: Double(contentOriginY),
            inRowOffset: 0,
            selection: controller.selection.range,
            dirtyBufferRows: dirtyBufferRows,
            bufferRowCount: terminal.scrollbackRows + terminal.rows)
        let rebuildsBefore = rowAccessibilityCache.rebuildCount
        let specs = rowAccessibilityCache.refresh(input)
        if rowAccessibilityCache.rebuildCount != rebuildsBefore {
            // Leave out the rows the window hides above or below the view.
            applyRowAccessibilityElements(specs.filter { $0.viewRow >= shift && $0.viewRow < shift + shown })
        }
        if let newOutput = rowAccessibilityCache.lastNewOutputText {
            announceOutput(newOutput)
        }
        // The selected-text walk is O(selection); only redo it when
        // the selection itself changed.
        if controller.selection.range != lastSelectionValueRange {
            lastSelectionValueRange = controller.selection.range
            let selectedText = selectedTextProvider?() ?? ((try? terminal.selectedText()) ?? "")
            accessibilityValue = TerminalRowAccessibilityCache.accessibilityValue(
                selectedCharacterCount: selectedText.count)
        }
    }

    /// One `UIAccessibilityElement` per visible row on the scroll view
    /// (the view's existing accessibility element); elements are reused
    /// by index across rebuilds. Frames are converted to screen
    /// coordinates, as `accessibilityFrame` requires.
    func applyRowAccessibilityElements(_ specs: [TerminalRowAccessibilitySpec]) {
        var elements: [UIAccessibilityElement] = []
        elements.reserveCapacity(specs.count)
        for (index, spec) in specs.enumerated() {
            let element: UIAccessibilityElement
            if index < rowAccessibilityElements.count {
                element = rowAccessibilityElements[index]
            } else {
                element = UIAccessibilityElement(accessibilityContainer: scrollView)
            }
            element.accessibilityLabel = spec.label
            element.accessibilityFrame = convert(spec.frame, to: nil)
            element.accessibilityTraits = spec.isSelected ? [.staticText, .selected] : [.staticText]
            element.accessibilityCustomActions = spec.linkActions.map { action in
                UIAccessibilityCustomAction(name: action.title) { [weak self] _ in
                    guard let self else { return false }
                    if let url = action.url {
                        services.openURL(url)
                        return true
                    }
                    if let filePath = action.filePath {
                        services.openURL(URL(fileURLWithPath: filePath))
                        return true
                    }
                    return false
                }
            }
            elements.append(element)
        }
        rowAccessibilityElements = elements
        scrollView.accessibilityElements = elements
        scrollView.isAccessibilityElement = elements.isEmpty
    }

    private func announceOutput(_ text: String) {
        let now = Date()
        if let post = outputAnnouncer.noteOutput(text, at: now) {
            UIAccessibility.post(notification: .announcement, argument: post)
        } else if outputAnnouncer.hasBufferedOutput {
            scheduleAnnouncementFlush()
        }
    }

    /// Delivers text the throttle held back, once the interval passes.
    private func scheduleAnnouncementFlush() {
        DispatchQueue.main.asyncAfter(deadline: .now() + TerminalOutputAnnouncer.minimumInterval + 0.05) { [weak self] in
            guard let self, let post = outputAnnouncer.flush(at: Date()) else { return }
            UIAccessibility.post(notification: .announcement, argument: post)
            if outputAnnouncer.hasBufferedOutput {
                scheduleAnnouncementFlush()
            }
        }
    }
}
#endif
