#if os(iOS)
import TerminalCore
import UIKit

/// NR-49a item 7: double tap selects a word, triple tap a logical line
/// (wrapped rows together), both through `SelectionTapGestures`.
extension TerminalView {
    @objc func doubleTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        handleDoubleTap(at: recognizer.location(in: self))
    }

    @objc func tripleTapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        handleTripleTap(at: recognizer.location(in: self))
    }

    func handleDoubleTap(at point: CGPoint) {
        let cell = cell(atViewPoint: point)
        guard let range = SelectionTapGestures.wordRange(in: terminal, at: cell) else { return }
        applySelection(range)
    }

    func handleTripleTap(at point: CGPoint) {
        let cell = cell(atViewPoint: point)
        guard let range = SelectionTapGestures.logicalLineRange(in: terminal, at: cell.row) else { return }
        applySelection(range)
    }

    /// Selects a range (absolute rows), with the handles, the haptic and
    /// the edit menu, like a long press.
    func applySelection(_ range: SelectionRange) {
        controller.selection.viewportTopRow = terminal.scrollbar().offset
        controller.setSelection(range)
        UISelectionFeedbackGenerator().selectionChanged()
        updateHandles()
        scheduleFrame()
        presentEditMenu()
    }
}
#endif
