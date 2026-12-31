import ShinKit

/// Waits, bounded, for the app to be active again (M99). iOS reports `inactive` for a moment while the app comes
/// back, and again as a signature or a protected read returns; only `background` ends the wait early.
public struct ForegroundCheck: Sendable {
    public enum Result: Sendable, Hashable {
        case active
        case timedOut
        case background
    }

    private let lifecycle: any LifecyclePhaseSource
    private let clock: any AppClock
    private let bound: Duration

    public init(lifecycle: any LifecyclePhaseSource, clock: any AppClock, bound: Duration = .seconds(10)) {
        self.lifecycle = lifecycle
        self.clock = clock
        self.bound = bound
    }

    public func untilActive() async -> Result {
        switch await lifecycle.currentPhase() {
        case .active: return .active
        case .background: return .background
        case .inactive: break
        }
        let lifecycle = lifecycle
        let clock = clock
        let bound = bound
        return await withTaskGroup(of: Result?.self) { group in
            group.addTask {
                for await phase in lifecycle.phases() {
                    if phase == .active { return .active }
                    if phase == .background { return .background }
                }
                return nil
            }
            group.addTask {
                do {
                    try await clock.sleep(for: bound)
                    return .timedOut
                } catch {
                    return nil
                }
            }
            var result = Result.timedOut
            for await next in group {
                if let next {
                    result = next
                    break
                }
            }
            group.cancelAll()
            return result
        }
    }

    /// The fixed reason a stop carries (`data.fail`).
    static func failCode(_ result: Result) -> String? {
        switch result {
        case .active: nil
        case .timedOut: "inactive_wait_timeout"
        case .background: "background"
        }
    }
}
