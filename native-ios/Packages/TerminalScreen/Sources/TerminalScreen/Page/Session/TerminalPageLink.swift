#if canImport(UIKit)
import AppCore
import Foundation

/// Keeps one terminal page in step with the session registry: status and title from the registry's updates, the
/// session's terminal stream, and the person's Retry, Disconnect and Close sent back to the registry.
@MainActor
public final class TerminalPageLink {
    public let registry: any SessionRegistry
    public let sessionID: String
    public private(set) weak var page: TerminalPageViewController?
    private var watcher: Task<Void, Never>?
    /// The registry call made for the person's last action.
    public private(set) var lastCall: Task<Void, Never>?

    public init(registry: any SessionRegistry, sessionID: String, page: TerminalPageViewController) {
        self.registry = registry
        self.sessionID = sessionID
        self.page = page
        page.onRetry = { [weak self] id in self?.send { await $0.retry(id) } }
        page.onSessionAction = { [weak self] action, id in
            switch action {
            case .disconnect: self?.send { await $0.disconnect(id) }
            case .close: self?.send { await $0.close(id) }
            case .rename, .details, .appearance, .paste, .customizeKeyBar: break
            }
        }
    }

    /// Starts following the registry; returns once the first snapshot and the terminal stream are in place.
    public func start() async {
        let updates = await registry.updates()
        if let terminal = await registry.terminal(of: sessionID) { page?.attach(terminal) }
        let id = sessionID
        watcher = Task { [weak self] in
            for await snapshot in updates {
                guard let self, let session = snapshot.session(id) else { continue }
                page?.apply(session: session)
            }
        }
        if let session = await registry.snapshot().session(id) { page?.apply(session: session) }
    }

    public func stop() {
        watcher?.cancel()
        watcher = nil
    }

    private func send(_ call: @escaping @Sendable (any SessionRegistry) async -> Void) {
        let registry = registry
        lastCall = Task { await call(registry) }
    }

    deinit {
        watcher?.cancel()
    }
}
#endif
