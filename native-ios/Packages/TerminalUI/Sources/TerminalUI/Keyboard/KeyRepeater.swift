import Foundation

/// Key repeat for hardware keys the terminal consumed: UIKit sends one
/// `pressesBegan` per press, so a held arrow or backspace repeats here,
/// after `initialDelay`, every `interval`. Times are seconds on any
/// monotonic clock.
public struct KeyRepeater {
    public static let initialDelay: TimeInterval = 0.5
    public static let interval: TimeInterval = 1.0 / 30
    static let maxCatchUp = 8

    public private(set) var held: HardwareKey?
    public private(set) var nextDeadline: TimeInterval?

    public init() {}

    public mutating func press(_ key: HardwareKey, at time: TimeInterval) {
        held = key
        nextDeadline = time + Self.initialDelay
    }

    public mutating func release(_ key: HardwareKey) {
        guard held?.hidUsage == key.hidUsage else { return }
        cancel()
    }

    public mutating func cancel() {
        held = nil
        nextDeadline = nil
    }

    /// How many repeats are due at `time`; advances past them. A stalled
    /// main thread gets at most `maxCatchUp` at once, never a burst.
    public mutating func due(at time: TimeInterval) -> Int {
        guard held != nil, let deadline = nextDeadline, time >= deadline else { return 0 }
        let count = Int(((time - deadline) / Self.interval).rounded(.down)) + 1
        nextDeadline = deadline + Double(count) * Self.interval
        if count > Self.maxCatchUp {
            nextDeadline = time + Self.interval
            return Self.maxCatchUp
        }
        return count
    }
}
