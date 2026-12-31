import AppCore
import Foundation
import SettingsUI
import ShinKit
import ShinModels
import ShinPlatform

/// Maps U16 `BackgroundKeepAliveSettings` (`ShinModels`) and open sessions onto `ShinPlatform.BackgroundKeepAlivePolicy`.
public enum BackgroundKeepAlivePolicyMapping {
    public static func scope(_ scope: ShinModels.BackgroundKeepAliveScope) -> ShinPlatform.BackgroundKeepAliveScope {
        switch scope {
        case .mostRecent: return .mostRecent
        case .pinned: return .pinned
        case .all: return .all
        }
    }

    public static func output(_ strategy: BackgroundTerminalStrategy) -> BackgroundKeepAliveOutputPolicy {
        switch strategy {
        case .readAndBuffer: return .buffer
        case .pauseReading: return .pause
        case .readAndDiscard: return .discard
        }
    }

    /// The registry's grace (`SessionPolicy.backgroundGrace`, 25 s) and a warning 10 s before it (M9: t = 15 s).
    public static func policy(
        from settings: BackgroundKeepAliveSettings, graceDuration: TimeInterval = 25,
        warningLeadTime: TimeInterval = 10
    ) -> BackgroundKeepAlivePolicy {
        BackgroundKeepAlivePolicy(
            scope: scope(settings.scope),
            output: output(settings.strategy),
            notificationsEnabled: settings.notificationsEnabled,
            graceDuration: graceDuration,
            warningLeadTime: warningLeadTime
        )
    }

    public static func sessions(from snapshot: RegistrySnapshot) -> [BackgroundKeepAliveSession] {
        snapshot.sessions
            .filter { !$0.isPlaceholder && $0.status == .connected }
            .map { session in
                BackgroundKeepAliveSession(
                    id: session.id,
                    isPinned: session.isPinnedForBackground,
                    lastActiveAt: session.lastOpenedAt
                )
            }
    }
}

/// Bridges the registry's single background grace to `BackgroundKeepAliveCoordinator` (#979 PW-C2, M9). The
/// registry is the only owner of background time and calls these from its `BackgroundTaskHost`: once per cycle when
/// its task is granted, when the grace ends, and on the return to the front. `.inactive` never reaches it (M99).
public actor BackgroundKeepAliveLifecycleAdapter {
    public let coordinator: BackgroundKeepAliveCoordinator
    public let warningLeadTime: Duration

    public init(coordinator: BackgroundKeepAliveCoordinator, warningLeadTime: Duration = .seconds(10)) {
        self.coordinator = coordinator
        self.warningLeadTime = warningLeadTime
    }

    /// The registry kept `grace.keptSessionIDs` until its one deadline; the warning is due `warningLeadTime` before.
    @discardableResult
    public func graceBegan(_ grace: BackgroundGrace) async -> [String] {
        let policy = BackgroundKeepAlivePolicy(
            scope: .all, notificationsEnabled: grace.notificationsEnabled,
            graceDuration: Self.seconds(grace.duration), warningLeadTime: Self.seconds(warningLeadTime))
        return await coordinator.beginGrace(keptSessionIDs: grace.keptSessionIDs, policy: policy)
    }

    public func graceEnded() async {
        await coordinator.graceEnded()
    }

    public func returnedToForeground() async {
        await coordinator.leaveBackground()
    }

    private static func seconds(_ duration: Duration) -> TimeInterval {
        let parts = duration.components
        return TimeInterval(parts.seconds) + TimeInterval(parts.attoseconds) / 1e18
    }
}

/// Preferred display link frame-rate range; the type lives in `ShinModels` beside `FrameBudget`.
public typealias TerminalFrameRateRangeSpec = FrameRateRangeSpec

@MainActor
public protocol TerminalFrameRateTarget: AnyObject {
    func applyTerminalFrameRate(_ setting: TerminalFrameRateSetting)
}

/// Fans out Settings ▸ Terminal ▸ Frame rate changes to all open terminal pages and newly opened pages.
@MainActor
public final class TerminalFrameRateFanout {
    public private(set) var current: TerminalFrameRateSetting
    private var targets: [ObjectIdentifier: WeakTarget] = [:]

    public init(current: TerminalFrameRateSetting = .auto) {
        self.current = current
    }

    public static func range(for setting: TerminalFrameRateSetting) -> TerminalFrameRateRangeSpec? {
        switch setting {
        case .auto: return nil
        case .fps30: return TerminalFrameRateRangeSpec(minimum: 30, maximum: 30, preferred: 30)
        case .fps60: return TerminalFrameRateRangeSpec(minimum: 60, maximum: 60, preferred: 60)
        case .fps120: return TerminalFrameRateRangeSpec(minimum: 80, maximum: 120, preferred: 120)
        }
    }

    public func register(_ target: any TerminalFrameRateTarget) {
        targets[ObjectIdentifier(target)] = WeakTarget(target: target)
        target.applyTerminalFrameRate(current)
    }

    public func unregister(_ target: any TerminalFrameRateTarget) {
        targets[ObjectIdentifier(target)] = nil
    }

    public func apply(_ setting: TerminalFrameRateSetting) {
        current = setting
        liveTargets.forEach { $0.applyTerminalFrameRate(setting) }
    }

    private var liveTargets: [any TerminalFrameRateTarget] {
        targets = targets.filter { $0.value.target != nil }
        return targets.values.compactMap(\.target)
    }

    private struct WeakTarget {
        weak var target: (any TerminalFrameRateTarget)?
    }
}
