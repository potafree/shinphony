import AppCore
import AppWiring
import Foundation
import Inventory
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest

final class DeadSessionHomeTests: XCTestCase {
    func testPrunedFinishedTargetMovesFromRecentToHistory() async throws {
        let server = ServerProfile(id: "host", name: "Host", host: "host.example", port: 22, username: "me")
        let target = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1)
        var finished = target
        finished.hcState = "finished"
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        try await defaults.write([server], to: DefaultsKeys.serverProfiles, receipt: receipt)
        let registry = OpenSessionRegistry(services: SessionServices(
            ensurer: FakeEnsurer { .targetGone(target) }, sources: ChainSessionSources(delivery: .main),
            servers: StoredServerCatalog(store: defaults), workspace: StoredWorkspace(store: defaults, receipt: receipt),
            settings: StoredBackgroundSettings(store: defaults), background: IdleBackground(),
            access: FixedMultiplexerAccess(.yes), traceLifecycle: IdleTraceLifecycle(),
            trace: RecordingTraceSink(), clock: ManualClock()))
        _ = await registry.restore(connect: false)
        let opened = await registry.open(OpenRequest(serverID: server.id, target: target, entry: .tap))
        let tab = try XCTUnwrap(opened)
        XCTAssertEqual(tab.failure, .targetGone)

        let discovered = [server.id: TreeDiscovery(targets: [finished])]
        let store = HerdrTreeStore()
        let original = await registry.snapshot()
        let before = HomeTree.build(servers: [server], snapshot: original, discovered: discovered, treeStore: store)
        XCTAssertEqual(HomeTree.recentCandidates(snapshot: original, tree: before, needsYouIds: []).count, 1)
        let ids = DeadSessionPruner.deadIDs(sessions: original.sessions, visibleSessionID: nil,
                                            discoveryProofs: [:], treeStore: store)
        let pruned = await registry.pruneDeadSessions(ids)
        XCTAssertEqual(pruned, [tab.id])
        let remaining = await registry.snapshot()
        let after = HomeTree.build(servers: [server], snapshot: remaining, discovered: discovered, treeStore: store)
        XCTAssertTrue(HomeTree.recentCandidates(snapshot: remaining, tree: after, needsYouIds: []).isEmpty)
        XCTAssertEqual(after.machines.first?.conversations.count, 0)
        XCTAssertEqual(after.machines.first?.history.map(\.target), [finished])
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
}
