import Foundation
import Sessions
import ShinModels

/// #898 wiring: one open lazy-history overlay of an hc terminal. It owns the `HcHistoryCoordinator`, feeds it the
/// live terminal's output counter, and publishes every state change to the overlay (`onState`). Reads run through
/// `runner` (one `hc read --lines N` exec on an ensured connection, zero interactive PTYs). UIKit-free, so the
/// hookup is testable on the host; the App layer presents `HcHistoryViewController` and forwards its callbacks.
@MainActor
public final class HcHistoryHookup {
    public let coordinator: HcHistoryCoordinator
    /// Called with the latest state after every change (also with `isFetching` while a read is in flight).
    public var onState: ((HcHistoryState) -> Void)?
    private var liveGeneration = 0
    private var closed = false

    public init(target: RemoteSessionTarget, runner: @escaping HcHistoryCoordinator.Runner) {
        coordinator = HcHistoryCoordinator(
            address: target.name, windows: target.hcWindows, session: target.hcSession, socket: target.hcSocket,
            runner: runner)
    }

    /// Reads the first page (200 lines) when the overlay opens.
    public func start() async { await loadOlder() }

    /// "Load older history": the next, larger page.
    public func loadOlder() async {
        guard !closed else { return }
        var busy = coordinator.state
        busy.isFetching = true
        onState?(busy)
        _ = await coordinator.loadOlder()
        guard !closed else { return }
        onState?(coordinator.state)
    }

    /// The live terminal received output: the overlay's "Back to Live" pill gets its dot.
    public func noteLiveOutput() {
        guard !closed else { return }
        liveGeneration &+= 1
        coordinator.noteLiveOutput(generation: liveGeneration)
        onState?(coordinator.state)
    }

    /// Dismissed or the session closed: cancels any read in flight; no more callbacks.
    public func close() {
        closed = true
        coordinator.close()
        onState = nil
    }
}
