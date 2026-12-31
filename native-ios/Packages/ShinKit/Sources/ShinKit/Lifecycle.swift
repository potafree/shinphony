/// The app's foreground state as logic sees it (M99). iOS reports `inactive` for a moment while the app comes back
/// and while a system sheet is up; an operation that needs the app in front waits for `active` (bounded) when it sees
/// `inactive`, and ends only on `background`.
public enum LifecyclePhase: Sendable, Hashable, CaseIterable {
    case active
    case inactive
    case background
}

/// The single reader of the app's lifecycle. The app target implements it; logic packages never ask `UIApplication`.
public protocol LifecyclePhaseSource: Sendable {
    func currentPhase() async -> LifecyclePhase
    /// The current phase first, then every change in order.
    func phases() -> AsyncStream<LifecyclePhase>
}
