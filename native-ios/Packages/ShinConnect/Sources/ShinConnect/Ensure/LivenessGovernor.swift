import Foundation
import ShinKit

/// How one transport notices a dead path (PW-D2, D1): the SSH keepalive interval (0 = none) and the kernel's
/// unacknowledged-data drop time (`TCP_RXT_CONNDROPTIME`). `ShinConnectSSH` turns it into an `SSHLivenessPolicy`.
public struct TransportLiveness: Sendable, Hashable {
    public var keepaliveSeconds: Int
    public var tcpDropSeconds: Int

    public init(keepaliveSeconds: Int, tcpDropSeconds: Int) {
        self.keepaliveSeconds = keepaliveSeconds
        self.tcpDropSeconds = tcpDropSeconds
    }
}

/// The one owner of liveness (PW-D2, D1). It reads the app phase, which tab is visible and the power and network
/// state, and gives every transport its class:
///
/// | Transport | keepalive | drop |
/// |---|---|---|
/// | visible tab, Wi-Fi | 30 s | 20 s |
/// | visible tab, cellular, Low Data Mode or Low Power Mode | 60 s | 20 s |
/// | tab not visible (or the app in the background) | 120 s | 45 s |
/// | `.service`, `.transfer`, `.screen` | none: their reads are their traffic, the lease TTL closes them | 20 s |
///
/// A path change probes the visible tab at once and marks the others suspect (`ConnectionPool.pathChanged`).
public struct LivenessGovernor: Sendable, Equatable {
    public var phase: LifecyclePhase
    /// The session the person sees, by its session id. A target switch prepares `<id>~<n>` beside it; that
    /// transport belongs to the same tab.
    public var visibleSessionID: String?
    public var power: PowerStateSnapshot

    public static let visibleWiFi = TransportLiveness(keepaliveSeconds: 30, tcpDropSeconds: 20)
    public static let visibleMetered = TransportLiveness(keepaliveSeconds: 60, tcpDropSeconds: 20)
    public static let hidden = TransportLiveness(keepaliveSeconds: 120, tcpDropSeconds: 45)
    public static let shared = TransportLiveness(keepaliveSeconds: 0, tcpDropSeconds: 20)

    public init(phase: LifecyclePhase = .active, visibleSessionID: String? = nil, power: PowerStateSnapshot = .nominal) {
        self.phase = phase
        self.visibleSessionID = visibleSessionID
        self.power = power
    }

    public func isVisible(_ role: EnsureRole) -> Bool {
        guard phase != .background, case .interactive(let id) = role, let visibleSessionID else { return false }
        return id == visibleSessionID || id.hasPrefix(visibleSessionID + "~")
    }

    public func liveness(for role: EnsureRole) -> TransportLiveness {
        guard role.transportClass == .interactive else { return Self.shared }
        guard isVisible(role) else { return Self.hidden }
        let metered = power.isExpensiveNetwork || power.isConstrainedNetwork || power.isLowPowerMode
        return metered ? Self.visibleMetered : Self.visibleWiFi
    }
}
