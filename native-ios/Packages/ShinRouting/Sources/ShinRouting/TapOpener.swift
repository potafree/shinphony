import Foundation
import ShinModels

/// Why a tapped push could not open its pane. Only `notFound` (the host answered) may say "isn't open any more";
/// everything else (not connected yet, a timeout, auth, transport) is `unreachable`.
public enum OpenFailure: Error, Sendable, Equatable {
    case notFound
    case unreachable
}

/// A route that cannot name a pane at all (Dart `ArgumentError`): read as `notFound`, nothing was asked of the host.
public struct InvalidRouteTarget: Error, Sendable {
    public init() {}
}

/// A cancelled or busy discovery is a decision, not a timing problem: never retried.
public struct DiscoveryCancelled: Error, Sendable {
    public init() {}
}

/// An unknown failure is never proof that the session is gone: a cold launch has no connection yet.
public func classifyOpenError(_ error: Error) -> OpenFailure {
    if let failure = error as? OpenFailure { return failure }
    if error is InvalidRouteTarget { return .notFound }
    return .unreachable
}

/// A Rex control failure code as an open failure: a pane the host no longer has is gone, as for tmux.
public func rexOpenFailure(code: String) -> OpenFailure {
    ["target_gone", "session_not_found"].contains(code) ? .notFound : .unreachable
}

/// What a tap finally did, and what is left to execute.
public struct TapOpenResult<Tab> {
    /// The destination that stands after the open attempt: the opened session, or the host's list.
    public var destination: RouteDestination
    /// The tab the route opened, when it did.
    public var opened: Tab?
}

/// Open the pane a tap names, waiting once for a host that is not up yet. A connection problem never becomes "isn't
/// open any more": one bounded wait, one retry, and only a host that answered "gone" produces the note.
public func openTappedSession<Tab>(
    tap: PushTap, plan: TapPlan?, hostKnown: Bool = true, pane: TapPane? = nil, openTabs: [OpenHostTab] = [],
    open: (RemoteSessionTarget) async throws -> Tab,
    awaitReachable: () async -> Bool
) async -> TapOpenResult<Tab> {
    let decided = decideTap(tap, plan: plan, hostKnown: hostKnown, openTabs: openTabs, pane: pane)
    guard let route = decided.route else { return TapOpenResult(destination: decided, opened: nil) }
    let target = notificationTarget(for: route)
    func gone(unreachable: Bool) -> RouteDestination {
        decideTap(tap, plan: plan, sessionAlive: false, unreachable: unreachable, hostKnown: hostKnown)
    }
    do {
        return TapOpenResult(destination: decided, opened: try await open(target))
    } catch {
        if classifyOpenError(error) == .notFound {
            return TapOpenResult(destination: gone(unreachable: false), opened: nil)
        }
    }
    guard await awaitReachable() else { return TapOpenResult(destination: gone(unreachable: true), opened: nil) }
    do {
        return TapOpenResult(destination: decided, opened: try await open(target))
    } catch {
        return TapOpenResult(destination: gone(unreachable: classifyOpenError(error) != .notFound), opened: nil)
    }
}

/// Retry `attempt` once, but only after the host answers (a list asked for before the connection was up).
public func retryOnceWhenReachable<T>(
    attempt: () async throws -> T, awaitReachable: () async -> Bool
) async throws -> T {
    do {
        return try await attempt()
    } catch {
        if classifyOpenError(error) == .notFound || error is DiscoveryCancelled { throw error }
        guard await awaitReachable() else { throw error }
        return try await attempt()
    }
}
