import Foundation

/// A modifier the key bar can hold for the next key.
public enum LockableModifier: String, CaseIterable, Sendable, Hashable {
    case control
    case alt
}

/// How a key bar modifier is held: not at all, for the next key only, or until it is tapped again.
public enum ModifierHold: Sendable, Hashable {
    case off
    case once
    case locked
}

/// The key bar's modifiers. A tap holds a modifier for the next key; a second tap within `lockWindow` or a long press
/// locks it; a tap on a held or locked modifier releases it.
public struct ModifierLock: Sendable, Equatable {
    public static let lockWindow: TimeInterval = 0.35

    private var holds: [LockableModifier: ModifierHold] = [:]
    private var tappedAt: [LockableModifier: TimeInterval] = [:]

    public init() {}

    public func hold(of modifier: LockableModifier) -> ModifierHold {
        holds[modifier] ?? .off
    }

    public var held: Set<LockableModifier> {
        Set(holds.filter { $0.value != .off }.keys)
    }

    public var isEmpty: Bool { held.isEmpty }

    public mutating func tap(_ modifier: LockableModifier, at time: TimeInterval) {
        let previous = tappedAt[modifier]
        tappedAt[modifier] = time
        switch hold(of: modifier) {
        case .off:
            holds[modifier] = .once
        case .once:
            if let previous, time - previous <= Self.lockWindow {
                holds[modifier] = .locked
            } else {
                holds[modifier] = .off
            }
        case .locked:
            holds[modifier] = .off
        }
    }

    public mutating func lock(_ modifier: LockableModifier) {
        holds[modifier] = .locked
    }

    /// The modifiers for one key; the ones held for one key are released.
    public mutating func consume() -> Set<LockableModifier> {
        let current = held
        for modifier in current where holds[modifier] == .once {
            holds[modifier] = .off
        }
        return current
    }

    public mutating func clear() {
        holds = [:]
    }
}
