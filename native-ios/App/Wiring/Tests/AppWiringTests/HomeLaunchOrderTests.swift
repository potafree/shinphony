import AppCore
import AppWiring
import Foundation
import HomeUI
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest

/// #716: after the migration, Home showed "Add your first computer" for ~10 s on every launch. The saved computers
/// are a plain defaults read (no keychain); the launch waited for the restore connect of the tab in front first,
/// which waits up to `entitlementWait` (10 s) for access checks and then for the secrets and Face ID path.
@MainActor
final class HomeLaunchOrderTests: XCTestCase {
    private static let computers = [
        ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me"),
        ServerProfile(id: "s2", name: "Build", host: "build.example", port: 22, username: "me"),
        ServerProfile(id: "s3", name: "Lab", host: "lab.example", port: 22, username: "me"),
    ]

    /// What one Home render showed, and when after the launch started.
    private struct Shown {
        var at: Duration
        var ids: [String]
    }

    private func launch(
        access: Tri, ensureDelay: Duration, entitlementWait: Duration, ensurer given: SlowEnsurer? = nil,
        awaitRestore: Bool = false
    ) async throws -> [Shown] {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        try await defaults.write(Self.computers, to: DefaultsKeys.serverProfiles, receipt: receipt)
        var tab = TerminalWorkspaceTabState(id: "a", serverId: "s1", title: "Studio")
        tab.remoteTarget = RemoteSessionTarget(manager: .tmux, name: "work")
        try await defaults.write(
            TerminalWorkspaceLayout(tabs: [tab], activeSessionId: "a"), to: DefaultsKeys.terminalWorkspace, receipt: receipt)
        let catalog = StoredServerCatalog(store: defaults)
        let registry = OpenSessionRegistry(
            services: SessionServices(
                ensurer: given ?? SlowEnsurer(delay: ensureDelay), sources: NoSources(), servers: catalog,
                workspace: StoredWorkspace(store: defaults, receipt: receipt),
                settings: StoredBackgroundSettings(store: defaults), background: NoBackground(),
                access: FixedMultiplexerAccess(access), traceLifecycle: NoTraceLifecycle(),
                trace: RecordingTraceSink(), clock: SystemAppClock()),
            policy: SessionPolicy(entitlementWait: entitlementWait))

        let clock = ContinuousClock()
        let started = clock.now
        var servers: [ServerProfile] = []
        var shown: [Shown] = []
        let restore = await AppLaunchSequence.openHome(
            registry: registry,
            loadServers: { servers = await catalog.servers() ?? [] },
            showHome: {
                let tree = HomeTree.build(servers: servers, snapshot: RegistrySnapshot(), discovered: [:])
                let ids = HomeListSnapshot.build(HomeListInput(tree: tree, expandedMachines: Set(servers.map(\.id)))).itemIds
                shown.append(Shown(at: clock.now - started, ids: ids))
            })
        if awaitRestore { await restore.value } else { restore.cancel() }
        return shown
    }

    private func assertComputersFirst(_ shown: [Shown], file: StaticString = #filePath, line: UInt = #line) {
        guard let first = shown.first else { return XCTFail("Home never rendered", file: file, line: line) }
        print("HOME716 first render at \(first.at), renders=\(shown.count)")
        XCTAssertLessThanOrEqual(first.at, .seconds(1), "computers visible within 1 s (was \(first.at))", file: file, line: line)
        for id in ["computer:s1", "computer:s2", "computer:s3"] {
            XCTAssertTrue(first.ids.contains(id), "\(id) in the first render: \(first.ids)", file: file, line: line)
        }
        XCTAssertFalse(shown.contains { $0.ids.contains("empty-home") }, "the first-run state is never shown", file: file, line: line)
    }

    /// The secrets and Face ID path of the tab in front takes 5 s.
    func testComputersShowWithinOneSecondWhileTheSecretsPathTakesFiveSeconds() async throws {
        assertComputersFirst(try await launch(access: .yes, ensureDelay: .seconds(5), entitlementWait: .seconds(10)))
    }

    /// What the sim trace measured on every launch: `connect.entitlement_wait access=unknown ms=10195..10613`.
    func testComputersShowWithinOneSecondWhileTheEntitlementIsUnknown() async throws {
        assertComputersFirst(try await launch(access: .unknown, ensureDelay: .zero, entitlementWait: .seconds(5)))
    }

    /// The tab in front is still connected after the first render, silently, as a restore (U4).
    func testTheTabInFrontStillConnectsAfterTheFirstRender() async throws {
        let ensurer = SlowEnsurer(delay: .zero)
        let shown = try await launch(access: .yes, ensureDelay: .zero, entitlementWait: .seconds(10), ensurer: ensurer,
                                     awaitRestore: true)
        assertComputersFirst(shown)
        XCTAssertEqual(ensurer.asked.map(\.entry), [.restore])
        XCTAssertEqual(ensurer.asked.map(\.intent), [.silent])
    }
}

/// Every ensure takes `delay` (the keychain, Face ID and dial of a restore), then needs the person.
private final class SlowEnsurer: ConnectionEnsurer, @unchecked Sendable {
    let delay: Duration
    private let lock = NSLock()
    private var calls: [(intent: ConnectIntent, entry: EnsureEntry)] = []
    init(delay: Duration) { self.delay = delay }

    var asked: [(intent: ConnectIntent, entry: EnsureEntry)] { lock.withLock { calls } }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        lock.withLock { calls.append((intent, entry)) }
        try? await Task.sleep(for: delay)
        return .cancelled
    }
    func disconnect(_ targetID: String) async {}
    func connectionEnded(_ targetID: String) async {}
}

private struct NoSources: SessionSourceFactory {
    struct Refused: Error {}
    func makeSource(on connection: EnsuredConnection, for session: OpenSession, size: TerminalSize) async throws -> sending SessionSource {
        throw Refused()
    }
}

private struct NoBackground: BackgroundTaskHost {
    func begin(onExpiring: @escaping @Sendable () -> Void) async -> Bool { false }
    func end() async {}
}

private struct NoTraceLifecycle: TraceLifecycle {
    func load() async {}
    func recordLaunch() {}
    func flush() async {}
}
