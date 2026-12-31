import Foundation
import ShinL10n

/// X11 / Engine C keysyms used by the Remote Screen special keys strip.
public enum ScreenKeysym {
    public static let backspace: UInt32 = 0xFF08
    public static let tab: UInt32 = 0xFF09
    public static let enter: UInt32 = 0xFF0D
    public static let escape: UInt32 = 0xFF1B
    public static let home: UInt32 = 0xFF50
    public static let left: UInt32 = 0xFF51
    public static let up: UInt32 = 0xFF52
    public static let right: UInt32 = 0xFF53
    public static let down: UInt32 = 0xFF54
    public static let pageUp: UInt32 = 0xFF55
    public static let pageDown: UInt32 = 0xFF56
    public static let end: UInt32 = 0xFF57
    public static let delete: UInt32 = 0xFFFF
    public static let insert: UInt32 = 0xFF63
    /// `F1` = `0xFFBE` … `F12` = `0xFFC9`.
    public static func function(_ number: Int) -> UInt32? {
        guard (1...12).contains(number) else { return nil }
        return 0xFFBE + UInt32(number - 1)
    }
    public static let shift: UInt32 = 0xFFE1
    public static let control: UInt32 = 0xFFE3
    public static let alt: UInt32 = 0xFFE7
    public static let command: UInt32 = 0xFFED
}

/// One Engine C key press or release event.
public struct ScreenKeyEvent: Sendable, Equatable {
    public let keysym: UInt32
    public let down: Bool

    public init(keysym: UInt32, down: Bool) {
        self.keysym = keysym
        self.down = down
    }
}

/// Sticky state of a modifier key on the floating key strip.
public enum ScreenModifierState: String, Sendable, Equatable {
    case off
    case once
    case locked
}

/// Special keys shown in the floating key strip (`NR-89`).
public enum ScreenSpecialKey: String, CaseIterable, Sendable, Equatable {
    case escape
    case tab
    case control
    case alt
    case command
    case left
    case up
    case down
    case right

    public var label: String {
        switch self {
        case .escape: "Esc"
        case .tab: "Tab"
        case .control: "Ctrl"
        case .alt: "Alt"
        case .command: "Cmd"
        case .left: "←"
        case .up: "↑"
        case .down: "↓"
        case .right: "→"
        }
    }

    public var accessibilityTitle: String {
        switch self {
        case .escape: L10n.Screen.keyEscape
        case .tab: L10n.Screen.keyTab
        case .control: L10n.Screen.keyControl
        case .alt: L10n.Screen.keyAlt
        case .command: L10n.Screen.keyCommand
        case .left: L10n.Screen.keyLeft
        case .up: L10n.Screen.keyUp
        case .down: L10n.Screen.keyDown
        case .right: L10n.Screen.keyRight
        }
    }

    public var keysym: UInt32 {
        switch self {
        case .escape: ScreenKeysym.escape
        case .tab: ScreenKeysym.tab
        case .control: ScreenKeysym.control
        case .alt: ScreenKeysym.alt
        case .command: ScreenKeysym.command
        case .left: ScreenKeysym.left
        case .up: ScreenKeysym.up
        case .down: ScreenKeysym.down
        case .right: ScreenKeysym.right
        }
    }

    public var isModifier: Bool {
        switch self {
        case .control, .alt, .command: true
        default: false
        }
    }
}

/// Sticky modifier state machine (`off` -> `once`, long-press -> `locked`, tap active -> `off`).
public struct ScreenStickyModifiers: Sendable, Equatable {
    public let lockWindowMicros: Int64
    private var states: [UInt32: ScreenModifierState] = [:]
    private var order: [UInt32] = []
    private var tappedAt: [UInt32: Int64] = [:]

    public init(lockWindowMicros: Int64 = 350_000) {
        self.lockWindowMicros = lockWindowMicros
    }

    public func state(of keysym: UInt32) -> ScreenModifierState {
        states[keysym] ?? .off
    }

    public var activeModifiers: [UInt32] {
        order
    }

    public var isEmpty: Bool {
        order.isEmpty
    }

    public mutating func tap(keysym: UInt32, nowMicros: Int64) {
        tappedAt[keysym] = nowMicros
        switch state(of: keysym) {
        case .off:
            states[keysym] = .once
            order.removeAll { $0 == keysym }
            order.append(keysym)
        case .once, .locked:
            states.removeValue(forKey: keysym)
            order.removeAll { $0 == keysym }
        }
    }

    public mutating func lock(keysym: UInt32) {
        states[keysym] = .locked
        order.removeAll { $0 == keysym }
        order.append(keysym)
    }

    public mutating func consume() -> [UInt32] {
        let held = order
        for keysym in held where states[keysym] == .once {
            states.removeValue(forKey: keysym)
            order.removeAll { $0 == keysym }
        }
        return held
    }

    public mutating func clear() {
        states.removeAll()
        order.removeAll()
        tappedAt.removeAll()
    }
}

/// Builds key press/release chords around active modifiers.
public enum ScreenKeyChordBuilder {
    public static func chord(modifiers: [UInt32], keysym: UInt32) -> [ScreenKeyEvent] {
        var events: [ScreenKeyEvent] = []
        events.reserveCapacity(modifiers.count * 2 + 2)
        for mod in modifiers {
            events.append(ScreenKeyEvent(keysym: mod, down: true))
        }
        events.append(ScreenKeyEvent(keysym: keysym, down: true))
        events.append(ScreenKeyEvent(keysym: keysym, down: false))
        for mod in modifiers.reversed() {
            events.append(ScreenKeyEvent(keysym: mod, down: false))
        }
        return events
    }
}
