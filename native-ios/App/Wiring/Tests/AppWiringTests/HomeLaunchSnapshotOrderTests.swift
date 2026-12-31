import AppCore
import AppWiring
import Foundation
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest

/// #720: Home's first frame rendered with an empty registry snapshot (Computers only), then the async watcher
/// delivered the restored sessions and "Continue Working" jumped in above Computers. The snapshot is seeded
/// before the first `showHome()`, so frame 0 already has the restored sessions.
@MainActor
final class HomeLaunchSnapshotOrderTests: XCTestCase {
    func testFrameZeroRendersWithRestoredSessionsAlreadySeeded() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        try await defaults.write(
            [ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")],
            to: DefaultsKeys.serverProfiles, receipt: receipt)
        var tab = TerminalWorkspaceTabState(id: "a", serverId: "s1", title: "Studio")
        tab.remoteTarget = RemoteSessionTarget(manager: .tmux, name: "work")
        try await defaults.write(
            TerminalWorkspaceLayout(tabs: [tab], activeSessionId: "a"), to: DefaultsKeys.terminalWorkspace, receipt: receipt)
        let catalog = StoredServerCatalog(store: defaults)
        let registry = OpenSessionRegistry(
            services: SessionServices(
                ensurer: IdleEnsurer(), sources: RefusingSources(), servers: catalog,
                workspace: StoredWorkspace(store: defaults, receipt: receipt),
                settings: StoredBackgroundSettings(store: defaults), background: IdleBackground(),
                access: FixedMultiplexerAccess(.yes), traceLifecycle: IdleTraceLifecycle(),
                trace: RecordingTraceSink(), clock: SystemAppClock()),
            policy: SessionPolicy(entitlementWait: .seconds(10)))

        // What AppCoordinator.snapshot is at each render: empty until seeded.
        var coordinatorSnapshot = RegistrySnapshot()
        var frameSessionCounts: [Int] = []
        let registryRef = registry
        let restore = await AppLaunchSequence.openHome(
            registry: registry,
            loadServers: {},
            seedSnapshot: { coordinatorSnapshot = $0 },
            showHome: { frameSessionCounts.append(coordinatorSnapshot.sessions.count) })
        restore.cancel()
        let restored = await registryRef.snapshot().sessions.count
        XCTAssertEqual(restored, 1, "the registry restored the saved session")
        XCTAssertEqual(frameSessionCounts, [1], "frame 0 already shows Continue Working (0 frames with Computers alone)")
    }
}

private final class IdleEnsurer: ConnectionEnsurer, @unchecked Sendable {
    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome { .cancelled }
    func disconnect(_ targetID: String) async {}
    func connectionEnded(_ targetID: String) async {}
}

private struct RefusingSources: SessionSourceFactory {
    struct Refused: Error {}
    func makeSource(on connection: EnsuredConnection, for session: OpenSession, size: TerminalSize) async throws -> sending SessionSource {
        throw Refused()
    }
}

private struct IdleBackground: BackgroundTaskHost {
    func begin(onExpiring: @escaping @Sendable () -> Void) async -> Bool { false }
    func end() async {}
}

private struct IdleTraceLifecycle: TraceLifecycle {
    func load() async {}
    func recordLaunch() {}
    func flush() async {}
}
