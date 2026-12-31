import Foundation
import TerminalCore

/// Hardware keyboard routing for one terminal, platform-neutral so it runs
/// on the Mac host: the app's interceptor first, ⌘ chords to the system's
/// key commands, Option to the platform unless `optionAsAlt`, everything
/// else through libghostty's key encoder, held keys repeated, and Kitty
/// release events when the program asked for them.
public final class TerminalKeyboard {
    public let controller: TerminalController
    /// The app sees every key down first; returning true consumes it.
    public var interceptor: ((HardwareKey) -> Bool)?
    /// Keys and commands that would write to the remote send nothing.
    public var isReadOnly = false
    /// Option acts as Alt/Meta instead of typing the layout's character.
    public var optionAsAlt = false
    /// App commands (session, tool, close); clipboard ones stay here.
    public var onCommand: ((TerminalCommand) -> Void)?
    /// Text for ⌘V.
    public var readPasteboard: (() -> String?)?
    /// Receives the selection on ⌘C.
    public var writePasteboard: ((String) -> Void)?
    public private(set) var repeater = KeyRepeater()
    private var repeatBytes: [UInt8] = []
    private var consumed = Set<Int>()
    private let encoder: KeyEncoder?

    public init(controller: TerminalController) {
        self.controller = controller
        encoder = try? KeyEncoder()
    }

    static func isModifier(_ hidUsage: Int) -> Bool {
        (0xE0 ... 0xE7).contains(hidUsage)
    }

    static func keyCode(hidUsage: Int) -> KeyCode? {
        hidUsage == 0x58 ? .numpadEnter : HardwareKey.keyCode(hidUsage: hidUsage)
    }

    static func isFunctionKey(_ key: KeyCode) -> Bool {
        key == .numpadEnter || HardwareKey.isFunctionKey(key)
    }

    /// Returns true when the key was consumed (sent, swallowed or
    /// intercepted); false sends it on to text input and the system.
    @discardableResult
    public func keyDown(_ key: HardwareKey, at time: TimeInterval) -> Bool {
        if interceptor?(key) == true { return true }
        if key.modifierFlags & HardwareKey.commandFlag != 0 || Self.isModifier(key.hidUsage) { return false }
        guard let code = Self.keyCode(hidUsage: key.hidUsage) else { return false }
        if isReadOnly { return true }
        if controller.composer.markedRange != nil { return false }
        let latched = controller.latchedModifiers
        let mods = key.mods.union(latched)
        let function = Self.isFunctionKey(code)
        if !function {
            guard mods.contains(.control) || (mods.contains(.alt) && optionAsAlt) else { return false }
        }
        guard let bytes = encode(code, mods: mods, text: function ? "" : key.characters, action: .press),
              !bytes.isEmpty
        else { return false }
        releaseLatch(latched)
        deliver(bytes)
        consumed.insert(key.hidUsage)
        repeatBytes = bytes
        repeater.press(key, at: time)
        return true
    }

    @discardableResult
    public func keyUp(_ key: HardwareKey) -> Bool {
        repeater.release(key)
        guard consumed.remove(key.hidUsage) != nil, !isReadOnly,
              let code = Self.keyCode(hidUsage: key.hidUsage),
              let bytes = encode(code, mods: key.mods, text: "", action: .release), !bytes.isEmpty
        else { return false }
        controller.onSend?(Data(bytes))
        return true
    }

    /// Sends the repeats due at `time`; returns how many went out.
    @discardableResult
    public func repeatDue(at time: TimeInterval) -> Int {
        let due = repeater.due(at: time)
        guard due > 0, !isReadOnly, !repeatBytes.isEmpty else { return 0 }
        guard controller.composer.markedRange == nil else {
            repeater.cancel()
            return 0
        }
        deliver(Array([[UInt8]](repeating: repeatBytes, count: due).joined()))
        return due
    }

    private func encode(_ code: KeyCode, mods: KeyMods, text: String, action: KeyAction) -> [UInt8]? {
        guard let encoder else { return nil }
        let unshifted = text.lowercased().unicodeScalars.first.map(\.value) ?? 0
        return try? {
            try encoder.sync(from: controller.terminal)
            encoder.macosOptionAsAlt = optionAsAlt
            return try encoder.encode(code, mods: mods, text: text, unshifted: unshifted, action: action)
        }()
    }

    private func releaseLatch(_ latched: KeyMods) {
        if latched.contains(.control) { controller.pressKeyBar(.ctrl) }
        if latched.contains(.alt) { controller.pressKeyBar(.alt) }
    }

    private func deliver(_ bytes: [UInt8]) {
        if !controller.follow.isFollowing || !controller.terminal.viewportAtBottom { controller.scrollToBottom() }
        controller.onSend?(Data(bytes))
    }

    public var nextRepeatDeadline: TimeInterval? { repeater.nextDeadline }

    public func cancelRepeat() {
        repeater.cancel()
    }

    /// Runs a registered command. Returns false when nothing handled it.
    @discardableResult
    public func perform(_ command: TerminalCommand) -> Bool {
        switch command {
        case .copy:
            guard let write = writePasteboard, let text = controller.copySelectionForPasteboard() else { return false }
            write(text)
            return true
        case .paste:
            guard !isReadOnly, let text = readPasteboard?(), !text.isEmpty else { return false }
            controller.paste(text)
            return true
        case .selectAll:
            controller.selectAll()
            return true
        default:
            guard let onCommand else { return false }
            onCommand(command)
            return true
        }
    }
}
