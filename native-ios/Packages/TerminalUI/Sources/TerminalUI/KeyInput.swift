import Foundation
import ShinL10n
import TerminalCore

/// A key on the key bar (spike_plan T-05).
public enum KeyBarKey: Equatable, Hashable {
    case escape, tab, ctrl, alt, left, down, up, right, enter
    case text(String)

    /// esc, tab, ctrl, alt, arrows, `|`, `~`, `/`, return.
    public static let standard: [KeyBarKey] = [
        .escape, .tab, .ctrl, .alt, .left, .down, .up, .right, .text("|"), .text("~"), .text("/"), .enter
    ]

    public var title: String {
        switch self {
        case .escape: return "esc"
        case .tab: return "tab"
        case .ctrl: return "ctrl"
        case .alt: return "alt"
        case .left: return "←"
        case .down: return "↓"
        case .up: return "↑"
        case .right: return "→"
        case .enter: return "⏎"
        case let .text(text): return text
        }
    }

    public var accessibilityLabel: String {
        switch self {
        case .escape: return L10n.TerminalKit.keyEscape
        case .tab: return L10n.TerminalKit.keyTab
        case .ctrl: return L10n.TerminalKit.keyControl
        case .alt: return L10n.TerminalKit.keyOption
        case .left: return L10n.TerminalKit.keyLeft
        case .down: return L10n.TerminalKit.keyDown
        case .up: return L10n.TerminalKit.keyUp
        case .right: return L10n.TerminalKit.keyRight
        case .enter: return L10n.TerminalKit.keyReturn
        case let .text(text): return text
        }
    }

    var keyCode: KeyCode? {
        switch self {
        case .escape: return .escape
        case .tab: return .tab
        case .left: return .arrowLeft
        case .down: return .arrowDown
        case .up: return .arrowUp
        case .right: return .arrowRight
        case .enter: return .enter
        case .ctrl, .alt, .text: return nil
        }
    }
}

/// Deterministic key-bar geometry (SP-16 item 3): every key keeps a
/// >=44 pt target, so the standard bar is wider than a portrait phone
/// and scrolls horizontally instead of truncating the last key; at
/// landscape widths the whole bar fits. The view lays its buttons out
/// at exactly these widths, so this math is what the screen shows.
public enum KeyBarLayout {
    public static let spacing: Double = 4
    public static let edgePadding: Double = 8
    public static let minimumButtonWidth: Double = 44
    /// 15 pt monospaced glyphs are ~9-10 pt wide; buttons add 8 pt of
    /// content inset on each side. Rounded up so the fixed width never
    /// truncates a title.
    private static let pointsPerCharacter: Double = 10
    private static let horizontalContentInsets: Double = 16

    public static func buttonWidth(for key: KeyBarKey) -> Double {
        max(minimumButtonWidth, Double(key.title.count) * pointsPerCharacter + horizontalContentInsets)
    }

    public static func contentWidth(for keys: [KeyBarKey]) -> Double {
        guard !keys.isEmpty else { return 0 }
        let buttons = keys.reduce(0) { $0 + buttonWidth(for: $1) }
        return edgePadding * 2 + buttons + spacing * Double(keys.count - 1)
    }

    public static func needsHorizontalScroll(for keys: [KeyBarKey], availableWidth: Double) -> Bool {
        contentWidth(for: keys) > availableWidth
    }
}

/// A hardware key press as UIKit reports it (`UIKey`), reduced to plain
/// values so routing is testable on the Mac.
public struct HardwareKey: Equatable {
    public static let shiftFlag = 1 << 17
    public static let controlFlag = 1 << 18
    public static let alternateFlag = 1 << 19
    public static let commandFlag = 1 << 20

    /// `UIKeyboardHIDUsage` raw value.
    public var hidUsage: Int
    /// `UIKeyModifierFlags` raw value.
    public var modifierFlags: Int
    /// `charactersIgnoringModifiers`.
    public var characters: String

    public init(hidUsage: Int, modifierFlags: Int, characters: String) {
        self.hidUsage = hidUsage
        self.modifierFlags = modifierFlags
        self.characters = characters
    }

    var mods: KeyMods {
        var mods: KeyMods = []
        if modifierFlags & Self.shiftFlag != 0 { mods.insert(.shift) }
        if modifierFlags & Self.controlFlag != 0 { mods.insert(.control) }
        if modifierFlags & Self.alternateFlag != 0 { mods.insert(.alt) }
        return mods
    }

    /// USB HID keyboard usage page (0x07) to libghostty keys.
    public static func keyCode(hidUsage: Int) -> KeyCode? {
        switch hidUsage {
        case 0x04 ... 0x1D: return KeyCode(rawValue: KeyCode.a.rawValue + UInt32(hidUsage - 0x04))
        case 0x1E ... 0x26: return KeyCode(rawValue: KeyCode.digit1.rawValue + UInt32(hidUsage - 0x1E))
        case 0x27: return .digit0
        case 0x28: return .enter
        case 0x29: return .escape
        case 0x2A: return .backspace
        case 0x2B: return .tab
        case 0x2C: return .space
        case 0x2D: return .minus
        case 0x2E: return .equal
        case 0x2F: return .bracketLeft
        case 0x30: return .bracketRight
        case 0x31: return .backslash
        case 0x33: return .semicolon
        case 0x34: return .quote
        case 0x35: return .backquote
        case 0x36: return .comma
        case 0x37: return .period
        case 0x38: return .slash
        case 0x39: return .capsLock
        case 0x3A ... 0x45: return KeyCode(rawValue: KeyCode.f1.rawValue + UInt32(hidUsage - 0x3A))
        case 0x49: return .insert
        case 0x4A: return .home
        case 0x4B: return .pageUp
        case 0x4C: return .delete
        case 0x4D: return .end
        case 0x4E: return .pageDown
        case 0x4F: return .arrowRight
        case 0x50: return .arrowLeft
        case 0x51: return .arrowDown
        case 0x52: return .arrowUp
        case 0x68 ... 0x6F: return KeyCode(rawValue: KeyCode.f13.rawValue + UInt32(hidUsage - 0x68))
        default: return nil
        }
    }

    /// Keys that type no text: they always go to the encoder.
    static func isFunctionKey(_ key: KeyCode) -> Bool {
        switch key {
        case .enter, .escape, .backspace, .tab, .insert, .home, .pageUp, .delete, .end, .pageDown,
             .arrowRight, .arrowLeft, .arrowDown, .arrowUp:
            return true
        default:
            return (KeyCode.f1.rawValue ... KeyCode.f20.rawValue).contains(key.rawValue)
        }
    }
}

/// Turns input into terminal bytes with libghostty's key encoder: text-input
/// events, key-bar keys (with sticky ctrl/alt) and hardware keys. Call
/// `sync(from:)` before encoding so cursor-key and keypad modes are current.
public final class KeyInput {
    private let encoder: KeyEncoder
    /// Modifiers latched by the key bar; they apply to the next key or
    /// typed character, then release.
    public private(set) var latched: KeyMods = []

    public init() throws {
        encoder = try KeyEncoder()
        // Option on an iPad keyboard sends Alt/Meta, like a terminal user expects.
        encoder.macosOptionAsAlt = true
    }

    public func sync(from terminal: Terminal) throws {
        try encoder.sync(from: terminal)
        // sync resets it; Option on an iPad keyboard (and the key bar's alt) is Alt.
        encoder.macosOptionAsAlt = true
    }

    public func toggleLatch(_ mods: KeyMods) {
        if latched.isSuperset(of: mods) { latched.subtract(mods) } else { latched.formUnion(mods) }
    }

    public func clearLatch() { latched = [] }

    private func takeLatch() -> KeyMods {
        defer { latched = [] }
        return latched
    }

    public func bytes(for event: InputEvent) throws -> [UInt8] {
        switch event {
        case .enter:
            return try encoder.encode(.enter, mods: takeLatch())
        case .newline:
            _ = takeLatch()
            return [0x0A]
        case .backspace:
            return try encoder.encode(.backspace, mods: takeLatch())
        case let .text(text):
            let mods = takeLatch()
            guard !mods.isEmpty else { return Array(text.utf8) }
            return try encodeTyped(text, mods: mods)
        }
    }

    public func bytes(forKeyBar key: KeyBarKey) throws -> [UInt8] {
        switch key {
        case .ctrl:
            toggleLatch(.control)
            return []
        case .alt:
            toggleLatch(.alt)
            return []
        case let .text(text):
            return try bytes(for: .text(text))
        default:
            guard let code = key.keyCode else { return [] }
            return try encoder.encode(code, mods: takeLatch())
        }
    }

    /// Bytes for a hardware key, or nil when the key should go on to the
    /// system: plain text keys (so IMEs see them), Command shortcuts, and
    /// any key while an IME is composing.
    public func bytes(forHardwareKey key: HardwareKey, composing: Bool = false) throws -> [UInt8]? {
        if composing { return nil }
        if key.modifierFlags & HardwareKey.commandFlag != 0 { return nil }
        guard let code = HardwareKey.keyCode(hidUsage: key.hidUsage) else { return nil }
        let mods = key.mods.union(takeLatchIfAny())
        if HardwareKey.isFunctionKey(code) {
            return try encoder.encode(code, mods: mods)
        }
        guard mods.contains(.control) || mods.contains(.alt) else { return nil }
        let text = key.characters
        let unshifted = text.lowercased().unicodeScalars.first.map { $0.value } ?? 0
        return try encoder.encode(code, mods: mods, text: text, unshifted: unshifted)
    }

    private func takeLatchIfAny() -> KeyMods { latched.isEmpty ? [] : takeLatch() }

    /// Cursor-key bytes for the spacebar trackpad (P2-1): `horizontal > 0`
    /// is right and `vertical > 0` is up. Each arrow goes through
    /// libghostty's encoder, so DECCKM (`ESC O C` vs `ESC [ C`) and the
    /// kitty keyboard flags are honoured. It deliberately does not consume
    /// the latched ctrl/alt; those still wait for the next real key.
    public func cursorBytes(horizontal: Int, vertical: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        if horizontal != 0 {
            let key: KeyCode = horizontal > 0 ? .arrowRight : .arrowLeft
            for _ in 0 ..< abs(horizontal) { out += try encoder.encode(key, mods: []) }
        }
        if vertical != 0 {
            let key: KeyCode = vertical > 0 ? .arrowUp : .arrowDown
            for _ in 0 ..< abs(vertical) { out += try encoder.encode(key, mods: []) }
        }
        return out
    }

    /// The bytes a paste sends: bracketed when the application enabled it,
    /// otherwise with newlines as carriage returns.
    public func pasteBytes(_ text: String, terminal: Terminal) throws -> [UInt8] {
        try encodePaste(text, bracketed: terminal.bracketedPaste)
    }

    private func encodeTyped(_ text: String, mods: KeyMods) throws -> [UInt8] {
        guard text.count == 1, let code = Self.keyCode(forCharacter: text) else {
            // No key for it (e.g. CJK): Alt still means an Escape prefix.
            return (mods.contains(.alt) ? [0x1B] : []) + Array(text.utf8)
        }
        let unshifted = text.lowercased().unicodeScalars.first.map { $0.value } ?? 0
        return try encoder.encode(code, mods: mods, text: text, unshifted: unshifted)
    }

    static func keyCode(forCharacter text: String) -> KeyCode? {
        guard let scalar = text.lowercased().unicodeScalars.first, text.unicodeScalars.count == 1 else { return nil }
        switch scalar {
        case "a" ... "z": return KeyCode(rawValue: KeyCode.a.rawValue + scalar.value - 97)
        case "1" ... "9": return KeyCode(rawValue: KeyCode.digit1.rawValue + scalar.value - 49)
        case "0": return .digit0
        case " ": return .space
        case "[": return .bracketLeft
        case "]": return .bracketRight
        case "\\": return .backslash
        case "-": return .minus
        case "=": return .equal
        case ";": return .semicolon
        case "'": return .quote
        case "`": return .backquote
        case ",": return .comma
        case ".": return .period
        case "/": return .slash
        default: return nil
        }
    }
}
