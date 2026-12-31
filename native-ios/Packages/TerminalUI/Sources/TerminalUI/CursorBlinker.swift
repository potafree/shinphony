import Foundation

/// The cursor's blink phase (NR-22): `interval` on, `interval` off, counted
/// from the last restart. It runs only while the cursor shape blinks
/// (DECSCUSR from the program or the Blink setting), the view is on screen
/// and the app is in the foreground; a stopped blinker shows the cursor.
/// A keystroke or output that moves the cursor restarts it "on".
///
/// #979 PW-B (D2): after `settleInterval` with no input or output the cursor
/// settles steady-on and no timer runs; the next keystroke or output restarts
/// it "on". In Low Power Mode it stays steady.
///
/// Times are seconds on one monotonic clock. Main thread.
public final class CursorBlinker {
    public static let interval = 0.5
    /// Idle time after which the cursor settles steady-on (D2).
    public static let settleInterval = 15.0

    public private(set) var isBlinking = false
    public private(set) var isOnScreen = false
    public private(set) var isAppActive = true
    public private(set) var isReduceMotion = false
    public private(set) var isBlinkAllowed = true
    public private(set) var isLowPowerMode = false
    private var phaseStart = 0.0
    /// The last keystroke or output (or the start of the run).
    private var lastActivity = 0.0

    public init() {}

    public var isRunning: Bool {
        isBlinking && isOnScreen && isAppActive && !isReduceMotion && isBlinkAllowed && !isLowPowerMode
    }

    public func setBlinking(_ blinking: Bool, at time: Double) {
        update(\.isBlinking, blinking, at: time)
    }

    public func setOnScreen(_ onScreen: Bool, at time: Double) {
        update(\.isOnScreen, onScreen, at: time)
    }

    public func setAppActive(_ active: Bool, at time: Double) {
        update(\.isAppActive, active, at: time)
    }

    public func setReduceMotion(_ reduceMotion: Bool, at time: Double) {
        update(\.isReduceMotion, reduceMotion, at: time)
    }

    public func setBlinkAllowed(_ allowed: Bool, at time: Double) {
        update(\.isBlinkAllowed, allowed, at: time)
    }

    public func setLowPowerMode(_ lowPower: Bool, at time: Double) {
        update(\.isLowPowerMode, lowPower, at: time)
    }

    /// A keystroke or output that moved the cursor: restart "on".
    public func reset(at time: Double) {
        phaseStart = time
        lastActivity = time
    }

    /// Output that left the cursor where it was: keeps the blink going (a
    /// settled cursor restarts "on") without moving the phase.
    public func noteActivity(at time: Double) {
        if isSettled(at: time) { phaseStart = time }
        lastActivity = time
    }

    /// Idle for `settleInterval`: steady on, no timer.
    public func isSettled(at time: Double) -> Bool {
        time >= lastActivity + Self.settleInterval
    }

    public func isOn(at time: Double) -> Bool {
        guard isRunning, !isSettled(at: time) else { return true }
        return phaseIsOn(at: time)
    }

    /// When the phase next changes, or nil while stopped or settled.
    public func nextFlip(after time: Double) -> Double? {
        guard isRunning, !isSettled(at: time) else { return nil }
        let next = phaseStart + (halfPeriods(at: time) + 1) * Self.interval
        let settle = lastActivity + Self.settleInterval
        if next < settle { return next }
        // The settle comes first: an off cursor turns on then and stays on.
        return phaseIsOn(at: time) ? nil : settle
    }

    private func phaseIsOn(at time: Double) -> Bool {
        halfPeriods(at: time).truncatingRemainder(dividingBy: 2) == 0
    }

    /// Whole intervals since the restart; a time on a boundary counts as
    /// the next interval even when the subtraction lands just below it.
    private func halfPeriods(at time: Double) -> Double {
        (max(time - phaseStart, 0) / Self.interval + 1e-9).rounded(.down)
    }

    private func update(_ flag: ReferenceWritableKeyPath<CursorBlinker, Bool>, _ value: Bool, at time: Double) {
        guard self[keyPath: flag] != value else { return }
        let wasRunning = isRunning
        self[keyPath: flag] = value
        if isRunning && !wasRunning {
            phaseStart = time
            lastActivity = time
        }
    }
}
