import Foundation
import ShinModels
import TerminalCore
import TerminalUI

/// Turns key bar presses into terminal bytes through the same libghostty encoder as a hardware keyboard, so a key
/// sends what the program's modes ask for (cursor keys, keypad, Kitty). Held modifiers apply to the next key bar key
/// and to the next typed character; a locked modifier stays held.
@MainActor
public final class KeyBarInput {
    public let controller: TerminalController
    public private(set) var lock = ModifierLock()
    public var tmuxPrefix: String?
    public var readPasteboard: (() -> String?)? {
        get { keyboard.readPasteboard }
        set { keyboard.readPasteboard = newValue }
    }
    public var onLockChange: ((ModifierLock) -> Void)?
    /// The paste key; the page routes it to `TerminalView.pasteFromPasteboard`
    /// so it asks before a multi-line paste like ⌘V and the edit menu. Nil:
    /// paste `readPasteboard` directly.
    public var onPaste: (() -> Void)?
    public var onCustomAction: ((String) -> Void)?
    public var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private let keyboard: TerminalKeyboard

    public init(controller: TerminalController) {
        self.controller = controller
        keyboard = TerminalKeyboard(controller: controller)
    }

    public func press(_ item: KeyBarItem) {
        switch item {
        case let .modifier(modifier):
            lock.tap(modifier, at: clock())
            lockChanged()
        case let .action(action):
            perform(action)
        case let .custom(id, _):
            onCustomAction?(id)
        }
    }

    public func longPress(_ item: KeyBarItem) {
        guard case let .modifier(modifier) = item else {
            press(item)
            return
        }
        lock.lock(modifier)
        lockChanged()
    }

    /// Call after the controller sent anything: typed text uses up a modifier held for one key.
    public func didSend() {
        guard controller.latchedModifiers != Self.keyMods(lock.held) else { return }
        _ = lock.consume()
        lockChanged()
    }

    private func perform(_ action: TerminalAccessoryAction) {
        switch action {
        case .paste:
            if let onPaste { onPaste() } else { keyboard.perform(.paste) }
        case .tmux:
            let sequence = action.sequence(tmuxPrefix: tmuxPrefix)
            guard !sequence.isEmpty else { return }
            controller.onSend?(Data(sequence.utf8))
        case .space:
            // Route through KeyInput (which sets macosOptionAsAlt = true and does not skip
            // unmodified non-function keys like TerminalKeyboard.keyDown does for insertText).
            _ = lock.consume()
            controller.pressKeyBar(.text(" "))
            lockChanged()
        case .commandModifier, .switcher, .attach, .voice:
            return
        default:
            guard let shortcut = action.shortcutKey, let usage = Self.hidUsage(shortcut) else { return }
            let held = Self.keyMods(lock.consume())
            let intrinsic = action.intrinsicModifiers
            let key = HardwareKey(
                hidUsage: usage,
                modifierFlags: Self.flags(held, shift: intrinsic.shift, control: intrinsic.control),
                characters: shortcut.literal ?? "")
            keyboard.keyDown(key, at: clock())
            keyboard.keyUp(key)
            lockChanged()
        }
    }

    private func lockChanged() {
        syncLatch()
        onLockChange?(lock)
    }

    private func syncLatch() {
        let wanted = Self.keyMods(lock.held)
        let current = controller.latchedModifiers
        if wanted.contains(.control) != current.contains(.control) { controller.pressKeyBar(.ctrl) }
        if wanted.contains(.alt) != current.contains(.alt) { controller.pressKeyBar(.alt) }
    }

    static func keyMods(_ modifiers: Set<LockableModifier>) -> KeyMods {
        var mods: KeyMods = []
        if modifiers.contains(.control) { mods.insert(.control) }
        if modifiers.contains(.alt) { mods.insert(.alt) }
        return mods
    }

    static func flags(_ held: KeyMods, shift: Bool, control: Bool) -> Int {
        var flags = 0
        if shift { flags |= HardwareKey.shiftFlag }
        if control || held.contains(.control) { flags |= HardwareKey.controlFlag }
        if held.contains(.alt) { flags |= HardwareKey.alternateFlag }
        return flags
    }

    static func hidUsage(_ key: TerminalShortcutKey) -> Int? {
        switch key {
        case .escape: return 0x29
        case .tab: return 0x2B
        case .enter: return 0x28
        case .space: return 0x2C
        case .backspace: return 0x2A
        case .delete: return 0x4C
        case .insert: return 0x49
        case .home: return 0x4A
        case .end: return 0x4D
        case .pageUp: return 0x4B
        case .pageDown: return 0x4E
        case .arrowRight: return 0x4F
        case .arrowLeft: return 0x50
        case .arrowDown: return 0x51
        case .arrowUp: return 0x52
        case .f1: return 0x3A
        case .f2: return 0x3B
        case .f3: return 0x3C
        case .f4: return 0x3D
        case .f5: return 0x3E
        case .f6: return 0x3F
        case .f7: return 0x40
        case .f8: return 0x41
        case .f9: return 0x42
        case .f10: return 0x43
        case .f11: return 0x44
        case .f12: return 0x45
        default:
            guard let literal = key.literal, let scalar = literal.unicodeScalars.first,
                  ("a" ... "z").contains(scalar)
            else { return nil }
            return 0x04 + Int(scalar.value - 97)
        }
    }
}
