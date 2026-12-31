import Foundation

/// Whether the app can execute a tap now.
public enum AppPhase: Sendable, Equatable, CaseIterable {
    /// The device is locked (or Face ID has not passed): nothing is shown.
    case locked
    /// Unlocked, but the shell or the host's connection is not ready.
    case connecting
    case ready
}

/// One delivered tap. `token` is the delivery's own id (the notification response or activity URL id), so the same
/// delivery handed over twice (launch options and the delegate) is one tap.
public struct PendingTap: Sendable, Equatable {
    public var token: String
    public var tap: PushTap
}

/// "Pending tap while locked / connecting": a tap that arrives before the app is ready is kept, and applied exactly
/// once when the phase becomes `ready`. A later tap replaces a kept one (the user's last intent); a replaced or
/// applied delivery never comes back.
public struct PendingTapGate: Sendable, Equatable {
    public private(set) var pending: PendingTap?
    public private(set) var phase: AppPhase = .locked
    /// Tokens dropped because a later tap replaced them.
    public private(set) var superseded: [String] = []
    private var seen: Set<String> = []

    public init() {}

    /// A tap arrived. Returns the tap to apply now, or nil when it is kept (not ready) or was seen before.
    public mutating func receive(token: String, tap: PushTap, phase: AppPhase) -> PendingTap? {
        self.phase = phase
        guard seen.insert(token).inserted else { return nil }
        let item = PendingTap(token: token, tap: tap)
        if phase == .ready {
            if let old = pending { superseded.append(old.token) }
            pending = nil
            return item
        }
        if let old = pending { superseded.append(old.token) }
        pending = item
        return nil
    }

    /// The phase changed. Returns the kept tap once, when the app became ready.
    public mutating func phaseChanged(_ phase: AppPhase) -> PendingTap? {
        self.phase = phase
        guard phase == .ready, let item = pending else { return nil }
        pending = nil
        return item
    }
}
