#if os(iOS)
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import UIKit

extension TerminalView {
    // MARK: Gestures

    @objc func tapped(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        for action in TouchPolicy.onTap(.touch, hasSelection: controller.hasSelection,
                                        reportsMouse: controller.reportsMouseClicks) {
            perform(action, at: recognizer.location(in: self))
        }
    }

    @objc func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        let point = recognizer.location(in: self)
        for action in TouchPolicy.onLongPressBegan(.touch) {
            perform(action, at: point)
        }
    }

    func perform(_ action: TouchAction, at point: CGPoint) {
        switch action {
        case .requestKeyboard:
            focusInput()
        case .reportClick:
            controller.reportTap(at: gridPoint(point))
        case .clearSelection:
            editMenu?.dismissMenu()
            controller.clearSelection()
            if controller.follow.isFollowing { scrollToBottom(animated: false) }
            updateHandles()
            scheduleFrame()
        case .selectWord:
            if controller.selectWord(at: gridPoint(point)) {
                UISelectionFeedbackGenerator().selectionChanged()
                updateHandles()
                scheduleFrame()
                presentEditMenu()
            } else {
                // Blank space: no word to select, so offer Paste and Select All where the finger is.
                presentEditMenu(at: point)
            }
        }
    }
}
#endif
