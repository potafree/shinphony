import Foundation
import Inventory
import ShinRouting

/// Executes a notification tap through ShinRouting (NR-40): resolves the
/// sealed/plain route, takes the one decision from the routing snapshot,
/// and hands the destination to the app exactly once. A tap whose session
/// is already open reuses that tab (`decide` returns `.reuseTab`); this
/// coordinator never opens a second one. A question tap that lands on the
/// agent's own pane additionally presents the question panel, once.
///
/// App wiring is NR-99: the snapshot provider reads the shell's tabs and
/// servers, `onDestination` executes the destination, and `onQuestion`
/// presents `QuestionPanelViewController` and wires its send.
@MainActor
public final class NotificationTapCoordinator {
    private let snapshotProvider: () -> RoutingSnapshot
    /// Sealed-route opening, run on the main actor (NR-99 supplies the
    /// sealed-envelope opener; the default opens nothing).
    private let openRoute: @MainActor (String, RouteEnvelope, String?) async throws -> [String: Any]?
    private let onDestination: (RouteDestination) -> Void
    private let onQuestion: ((TaskQuestion, RouteDestination) -> Void)?

    public init(
        snapshot: @escaping () -> RoutingSnapshot,
        openRoute: @escaping @MainActor (String, RouteEnvelope, String?) async throws -> [String: Any]? = { _, _, _ in nil },
        onDestination: @escaping (RouteDestination) -> Void,
        onQuestion: ((TaskQuestion, RouteDestination) -> Void)? = nil
    ) {
        snapshotProvider = snapshot
        self.openRoute = openRoute
        self.onDestination = onDestination
        self.onQuestion = onQuestion
    }

    /// Handle one tapped push. `sessionAlive`/`unreachable` are the host's
    /// answer when the open path asked it (`openTappedSession`): gone falls
    /// back to the host's list with `taskSessionGone`; unreachable falls
    /// back to the same list with no note — a connection problem is never
    /// proof the session is gone.
    @discardableResult
    public func handle(
        _ tap: PushTap,
        question: TaskQuestion? = nil,
        sessionAlive: Bool = true,
        unreachable: Bool = false
    ) async -> RouteDestination {
        let destination = await resolveDestination(tap, sessionAlive: sessionAlive, unreachable: unreachable)
        onDestination(destination)
        if let question, tapLandsOnAgentPane(destination) {
            onQuestion?(question, destination)
        }
        return destination
    }

    /// Resolve first, so the scene can await the destination's actual presentation before handling a question.
    public func resolveDestination(_ tap: PushTap, sessionAlive: Bool = true,
                                   unreachable: Bool = false) async -> RouteDestination {
        let plan = await resolvePlan(tap)
        return decide(tap, plan: plan, in: snapshotProvider(), sessionAlive: sessionAlive, unreachable: unreachable)
    }

    /// Mirrors ShinRouting `planTap` on the main actor (its `RouteOpener`
    /// result, `[String: Any]?`, cannot cross from the main actor into
    /// `planTap`'s concurrent context): a plaintext route plans open; a
    /// sealed envelope is opened and planned from what it names; an
    /// NSE-opened `contextJSON` route plans open; a private tap with no
    /// readable route lists its host; anything else carries no routing
    /// data (an old plaintext push) and plans nil.
    private func resolvePlan(_ tap: PushTap) async -> TapPlan? {
        if let plain = tap.context { return .open(plain) }
        var opened: [String: Any]?
        if let envelope = tap.route {
            opened = (try? await openRoute(tap.hostId, envelope, tap.hostRef)) ?? nil
        }
        let decoded = Self.decodedObject(tap.contextJSON)
        let prefer = sessionManager(forMux: opened?["multiplexer"] as? String)
            ?? sessionManager(forMux: decoded?["multiplexer"] as? String)
        if let route = AgentRouteContext.fromRoute(opened ?? decoded) { return .open(route) }
        if tap.isPrivate { return .list(prefer: prefer) }
        return nil
    }

    private static func decodedObject(_ json: String?) -> [String: Any]? {
        guard let json, let data = json.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return value as? [String: Any]
    }
}
