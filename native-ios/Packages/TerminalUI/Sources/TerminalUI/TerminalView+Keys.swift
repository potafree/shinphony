#if os(iOS)
import Metal
import QuartzCore
import TerminalCore
import TerminalRenderer
import UIKit

extension TerminalView {
    // MARK: Key bar and hardware keys

    func keyBarPressed(_ key: KeyBarKey) {
        reevaluatePresence()
        controller.pressKeyBar(key)
        keyBar.setLatched(controller.latchedModifiers)
        UIDevice.current.playInputClick()
    }

    func afterTextInput() {
        keyBar.setLatched(controller.latchedModifiers)
        updateMarkedText()
    }

    public override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        reevaluatePresence()
        var unhandled = Set<UIPress>()
        for press in presses {
            if hardwareKeyDown(press) {
                handledPresses.insert(press)
            } else {
                unhandled.insert(press)
            }
        }
        keyBar.setLatched(controller.latchedModifiers)
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    /// Presses this view consumed in `pressesBegan` end here too; the rest
    /// go on, so the responder chain sees balanced begin/end pairs.
    func passOn(_ presses: Set<UIPress>) -> Set<UIPress> {
        let ours = presses.intersection(handledPresses)
        handledPresses.subtract(ours)
        return presses.subtracting(ours)
    }

    public override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        presses.forEach(hardwareKeyUp)
        let rest = passOn(presses)
        if !rest.isEmpty { super.pressesEnded(rest, with: event) }
    }

    public override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        cancelKeyRepeat()
        let rest = passOn(presses)
        if !rest.isEmpty { super.pressesCancelled(rest, with: event) }
    }

    // MARK: Responder

    public override var canBecomeFirstResponder: Bool { true }

    @discardableResult
    public override func becomeFirstResponder() -> Bool {
        let wasFirst = isFirstResponder
        reevaluatePresence()
        let became = super.becomeFirstResponder()
        if became, !wasFirst { onInputFocusChange?(true) }
        return became
    }

    @discardableResult
    public override func resignFirstResponder() -> Bool {
        let wasFirst = isFirstResponder
        let resigned = super.resignFirstResponder()
        if resigned, wasFirst { onInputFocusChange?(false) }
        return resigned
    }

    public override var inputAccessoryView: UIView? {
        configuration.showsKeyBar ? keyBar : nil
    }
}
#endif
