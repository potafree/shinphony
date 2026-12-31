#if os(iOS)
import ObjectiveC
import QuartzCore
import UIKit

final class HardwareKeyboardRuntime {
    let keyboard: TerminalKeyboard
    var repeatTimer: Timer?

    init(controller: TerminalController) {
        keyboard = TerminalKeyboard(controller: controller)
        keyboard.readPasteboard = { UIPasteboard.general.string }
        keyboard.writePasteboard = { UIPasteboard.general.string = $0 }
    }
}

private var hardwareKeyboardRuntimeKey: UInt8 = 0

extension HardwareKey {
    init(_ key: UIKey) {
        self.init(hidUsage: key.keyCode.rawValue, modifierFlags: key.modifierFlags.rawValue,
                  characters: key.charactersIgnoringModifiers)
    }
}

extension TerminalView {
    var hardwareKeyboardRuntime: HardwareKeyboardRuntime {
        if let runtime = objc_getAssociatedObject(self, &hardwareKeyboardRuntimeKey) as? HardwareKeyboardRuntime {
            return runtime
        }
        let runtime = HardwareKeyboardRuntime(controller: controller)
        objc_setAssociatedObject(self, &hardwareKeyboardRuntimeKey, runtime, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return runtime
    }

    /// Hardware keyboard routing: interceptor, read-only, Option-as-Alt,
    /// app commands (`onCommand`).
    public var hardwareKeyboard: TerminalKeyboard { hardwareKeyboardRuntime.keyboard }

    /// A press began; returns true when the terminal consumed it.
    func hardwareKeyDown(_ press: UIPress) -> Bool {
        guard let key = press.key else { return false }
        return hardwareKeyDown(HardwareKey(key), at: CACurrentMediaTime())
    }

    func hardwareKeyDown(_ key: HardwareKey, at time: TimeInterval) -> Bool {
        let handled = controller.inputTrace.withSource(.hwkey) { hardwareKeyboard.keyDown(key, at: time) }
        scheduleKeyRepeat()
        return handled
    }

    func hardwareKeyUp(_ press: UIPress) {
        guard let key = press.key else { return }
        hardwareKeyUp(HardwareKey(key))
    }

    func hardwareKeyUp(_ key: HardwareKey) {
        controller.inputTrace.withSource(.hwkey) { _ = hardwareKeyboard.keyUp(key) }
        scheduleKeyRepeat()
    }

    func cancelKeyRepeat() {
        hardwareKeyboard.cancelRepeat()
        scheduleKeyRepeat()
    }

    private func scheduleKeyRepeat() {
        let runtime = hardwareKeyboardRuntime
        runtime.repeatTimer?.invalidate()
        runtime.repeatTimer = nil
        guard let deadline = hardwareKeyboard.nextRepeatDeadline else { return }
        let timer = Timer(timeInterval: max(deadline - CACurrentMediaTime(), 0), repeats: false) { [weak self] _ in
            guard let self else { return }
            self.controller.inputTrace.withSource(.hwkey) {
                _ = self.hardwareKeyboard.repeatDue(at: CACurrentMediaTime())
            }
            self.scheduleKeyRepeat()
        }
        RunLoop.main.add(timer, forMode: .common)
        runtime.repeatTimer = timer
    }

    public override var keyCommands: [UIKeyCommand]? {
        TerminalCommand.all.map { command in
            let action: Selector
            switch command {
            case .copy: action = #selector(copy(_:))
            case .paste: action = #selector(paste(_:))
            case .selectAll: action = #selector(selectAll(_:))
            default: action = #selector(performTerminalCommand(_:))
            }
            let keyCommand = UIKeyCommand(title: command.title, action: action, input: command.input,
                                          modifierFlags: .command)
            keyCommand.discoverabilityTitle = command.title
            return keyCommand
        }
    }

    @objc func performTerminalCommand(_ sender: UIKeyCommand) {
        guard let command = TerminalCommand.all.first(where: { $0.input == sender.input }) else { return }
        hardwareKeyboard.perform(command)
    }

    public override func target(forAction action: Selector, withSender sender: Any?) -> Any? {
        if action == #selector(performTerminalCommand(_:)) {
            return hardwareKeyboard.onCommand == nil ? next?.target(forAction: action, withSender: sender) : self
        }
        return super.target(forAction: action, withSender: sender)
    }
}
#endif
