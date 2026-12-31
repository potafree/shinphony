import AppCore
import Sessions
import ShinModels
import ShinKit
import XCTest

final class DeadSessionPrunerTests: XCTestCase {
    private let hcTarget = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core", hcCreatedMs: 1)
    private let tmuxTarget = RemoteSessionTarget(manager: .tmux, name: "work")
    private let rexTarget = RemoteSessionTarget(manager: .rex, name: "work")

    private func tab(_ id: String, _ target: RemoteSessionTarget? = nil,
                     status: SessionStatus = .disconnected, failure: SessionFailure? = nil,
                     placeholder: Bool = false) -> OpenSession {
        .init(id: id, serverID: "host", title: id, target: target, status: status,
              failure: failure, isPlaceholder: placeholder)
    }

    private func dead(_ tabs: [OpenSession], visible: String? = nil,
                      proofs: [String: ServerDiscoveryProof] = [:],
                      store: HerdrTreeStore = HerdrTreeStore()) -> Set<String> {
        DeadSessionPruner.deadIDs(sessions: tabs, visibleSessionID: visible,
                                  discoveryProofs: proofs, treeStore: store)
    }

    private func proof(_ managers: Set<RemoteSessionManager>,
                       targets: [RemoteSessionTarget] = [], core: String? = "core",
                       peers: Set<String> = [], epoch: UInt64? = nil) -> [String: ServerDiscoveryProof] {
        ["host": .init(succeededManagers: managers, liveTargets: targets, hostCoreID: core,
                       connectedHcPeers: peers, hcTreeEpoch: epoch)]
    }

    private func record(_ store: HerdrTreeStore, rows: String,
                        target: RemoteSessionTarget? = nil, source: HerdrTreeStore.Source = .discoveryRead,
                        serverID: String = "host", entry: RemoteSessionTarget? = nil) {
        store.record(rows: HcProvider.parseListJSON(rows), for: target ?? hcTarget, serverID: serverID,
                     source: source, startedEpoch: store.beginEpoch(),
                     entries: entry.map { [.init(target: $0, status: nil, template: nil)] } ?? [])
    }

    func testOfflineUnprobedAndFailedProvidersNeverAuthorizeDeletion() {
        let tabs = [tab("hc", hcTarget), tab("tmux", tmuxTarget), tab("rex", rexTarget)]
        let store = HerdrTreeStore()
        record(store, rows: #"{"terminals":[]}"#)
        XCTAssertEqual(dead(tabs, store: store), [])
        XCTAssertEqual(dead(tabs, proofs: proof([]), store: store), [])
        XCTAssertEqual(dead(tabs, proofs: proof([.tmux], targets: [tmuxTarget]), store: store), [])
        XCTAssertEqual(dead(tabs, proofs: proof([.tmux]), store: store), ["tmux"])
    }

    func testSuccessfulNonHcReadsCanProveMissingTargets() {
        let tabs = [tab("tmux", tmuxTarget), tab("rex", rexTarget)]
        XCTAssertEqual(dead(tabs, proofs: proof([.tmux, .rex])), ["tmux", "rex"])
        XCTAssertEqual(dead(tabs, proofs: proof([.tmux, .rex], targets: [tmuxTarget, rexTarget])), [])
    }

    func testTmuxAndByobuMatchDiscoveryWithPartialSavedIncarnation() throws {
        let field = "__SHINPHONY_FIELD__"
        let line = ["work", "0", "1", "$1", "100", "1700000000", "/srv"].joined(separator: field)
        let result = RemoteSessionDiscovery.parse("""
            __SHINPHONY_REMOTE_TMUX__
            __SHINPHONY_AVAILABLE__
            \(line)
            __SHINPHONY_REMOTE_BYOBU__
            __SHINPHONY_AVAILABLE__
            \(line)
            """)
        for manager: RemoteSessionManager in [.tmux, .byobu] {
            let live = try XCTUnwrap(result.sessions.first { $0.manager == manager })
            XCTAssertEqual(live.sessionId, "$1")
            XCTAssertEqual(live.serverPid, 100)
            XCTAssertEqual(live.sessionCreated, 1_700_000_000)
            let evidence = proof([manager], targets: [live])
            let nameOnly = RemoteSessionTarget(manager: manager, name: live.name)
            var noCreated = live
            noCreated.sessionCreated = nil
            var noPid = live
            noPid.serverPid = nil
            var noID = live
            noID.sessionId = nil
            XCTAssertEqual(dead([tab("name", nameOnly), tab("created", noCreated),
                                 tab("pid", noPid), tab("id", noID)], proofs: evidence), [])
            var renamed = live
            renamed.name = "renamed"
            XCTAssertEqual(dead([tab("renamed", renamed)], proofs: evidence), [])
            var liveWithoutCreated = live
            liveWithoutCreated.sessionCreated = nil
            XCTAssertEqual(dead([tab("saved-created", live)], proofs: proof([manager], targets: [liveWithoutCreated])), [])
            var replaced = live
            replaced.sessionCreated = 1_700_000_001
            XCTAssertEqual(dead([tab("replaced", replaced)], proofs: evidence), ["replaced"])
            replaced = live
            replaced.sessionId = "$2"
            XCTAssertEqual(dead([tab("replaced-id", replaced)], proofs: evidence), ["replaced-id"])
            var otherManager = live
            otherManager.manager = manager == .tmux ? .byobu : .tmux
            XCTAssertEqual(dead([tab("foreign", nameOnly)], proofs: proof([manager], targets: [otherManager])), ["foreign"])
        }
    }

    func testUnconsumedPushRoutesAndInvalidHcAddressesCannotBePrunedByAbsence() {
        let store = HerdrTreeStore()
        record(store, rows: #"{"terminals":[]}"#)
        var pushedTmux = tmuxTarget
        pushedTmux.name = "Task session"
        pushedTmux.notificationEvent = "event"
        var pushedHc = hcTarget
        pushedHc.notificationEvent = "event"
        var unresolvedHc = pushedHc
        unresolvedHc.name = "Task session"
        var invalidHc = unresolvedHc
        invalidHc.notificationEvent = nil
        let proof = proof([.hc, .tmux])
        let tabs = [tab("push-tmux", pushedTmux), tab("push-hc", pushedHc),
                    tab("unresolved", unresolvedHc), tab("invalid-hc", invalidHc)]
        XCTAssertEqual(dead(tabs, proofs: proof, store: store), [])
        var finishedRoute = pushedHc
        finishedRoute.hcState = "finished"
        XCTAssertEqual(dead([tab("finished-route", finishedRoute)], proofs: proof, store: store), [])
        XCTAssertEqual(dead([tab("gone", pushedTmux, status: .failed, failure: .targetGone)], proofs: proof, store: store), ["gone"])
        var confirmed = tab("confirmed", pushedHc)
        confirmed.markRemoteEndConfirmed()
        XCTAssertEqual(dead([confirmed], proofs: proof, store: store), ["confirmed"])
    }

    func testMissingFederatedTargetNeedsConnectedPeerButFinishedRowStillProvesEnd() throws {
        let store = HerdrTreeStore()
        let peer = RemoteSessionTarget(manager: .hc, name: "devbox/t6x", hcCoreId: "core", hcCreatedMs: 1)
        record(store, rows: #"{"terminals":[]}"#)
        let tabs = [tab("peer", peer)]
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), [])
        var previousHub = peer
        previousHub.hcCoreId = "old-core"
        XCTAssertEqual(dead([tab("older-hub", previousHub)], proofs: proof([.hc]), store: store), [])
        let recordEpoch = try XCTUnwrap(store.livenessSnapshot(for: peer, serverID: "host")?.snapshot.epoch)
        let connected = proof([.hc], peers: ["devbox"], epoch: recordEpoch)
        XCTAssertEqual(dead(tabs, proofs: connected, store: store), ["peer"])
        XCTAssertEqual(dead(tabs, proofs: proof([.hc], peers: ["another"]), store: store), [])
        // A newer list without its own peer state cannot use the old connected-peer proof.
        record(store, rows: #"{"terminals":[]}"#, source: .helpersViewer)
        XCTAssertEqual(dead(tabs, proofs: connected, store: store), [])
        record(store, rows: #"{"terminals":[{"address":"devbox/t6x","state":"finished"}]}"#, entry: peer)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), ["peer"])
        var replacement = peer
        replacement.hcCreatedMs = 2
        record(store, rows: #"{"terminals":[{"address":"devbox/t6x","state":"live"}]}"#, entry: replacement)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), ["peer"])
    }

    func testHcRequiresAnAcceptedNonStaleFullSnapshot() {
        let tabs = [tab("hc", hcTarget)]
        let store = HerdrTreeStore()
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), [])
        record(store, rows: #"{"terminals":[]}"#, source: .attachCheck)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), [])
        record(store, rows: #"{"terminals":[]}"#, serverID: "other")
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), [])
        record(store, rows: #"{"terminals":[]}"#)
        store.markStale(for: hcTarget, serverID: "host", startedEpoch: store.beginEpoch())
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), [])
    }

    func testHcMissingFinishedAndReplacedIncarnation() {
        let tabs = [tab("hc", hcTarget)]
        let store = HerdrTreeStore()
        record(store, rows: #"{"terminals":[{"address":"t1","state":"live"}]}"#, entry: hcTarget)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), [])
        record(store, rows: #"{"terminals":[]}"#)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), ["hc"])
        record(store, rows: #"{"terminals":[{"address":"t1","state":"finished"}]}"#)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), ["hc"])
        var replacement = hcTarget
        replacement.hcCreatedMs = 2
        record(store, rows: #"{"terminals":[{"address":"t1","state":"live"}]}"#, entry: replacement)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc]), store: store), ["hc"])
        replacement.hcCoreId = "new-core"
        record(store, rows: #"{"terminals":[{"address":"t1","state":"live"}]}"#, target: replacement)
        XCTAssertEqual(dead(tabs, proofs: proof([.hc], core: "new-core"), store: store), ["hc"])
    }

    func testUnknownSavedCoreUsesOnlyMatchingHostEvidence() {
        var legacy = hcTarget
        legacy.hcCoreId = nil
        let store = HerdrTreeStore()
        record(store, rows: #"{"terminals":[]}"#)
        XCTAssertEqual(dead([tab("hc", legacy)], proofs: proof([.hc], core: "other"), store: store), [])
        XCTAssertEqual(dead([tab("hc", legacy)], proofs: proof([.hc]), store: store), ["hc"])
    }

    func testVisibleDeadSessionsRemainUntilLeaving() {
        var confirmed = tab("confirmed", hcTarget)
        confirmed.markRemoteEndConfirmed()
        var finished = hcTarget
        finished.hcState = "finished"
        let store = HerdrTreeStore()
        record(store, rows: #"{"terminals":[]}"#)
        let tabs = [tab("gone", tmuxTarget, status: .failed, failure: .targetGone),
                    confirmed, tab("finished", finished), tab("missing", hcTarget), tab("shell")]
        for session in tabs {
            XCTAssertEqual(dead([session], visible: session.id, proofs: proof([.hc]), store: store), [])
            XCTAssertEqual(dead([session], proofs: proof([.hc]), store: store), [session.id])
        }
        XCTAssertEqual(dead([tab("finished", finished)]), ["finished"])
    }

    func testActiveNeedsUserAndPlaceholderAreProtectedEvenWithConfirmedEnd() {
        for status: SessionStatus in [.connected, .connecting, .reconnecting, .needsUser(.target)] {
            XCTAssertEqual(dead([tab("active", hcTarget, status: status, failure: .targetGone),
                                 tab("shell", status: status)]), [])
        }
        XCTAssertEqual(dead([tab("placeholder", placeholder: true),
                             tab("bound-placeholder", hcTarget, failure: .targetGone, placeholder: true)]), [])
        var switching = tab("switching", hcTarget, failure: .targetGone)
        switching.pendingTarget = tmuxTarget
        XCTAssertEqual(dead([switching]), [])
    }

    func testDisconnectedAndFailedBareShellsArePruned() {
        XCTAssertEqual(dead([tab("disconnected"), tab("failed", status: .failed),
                             tab("connected", status: .connected), tab("visible")],
                            visible: "visible"), ["disconnected", "failed"])
    }

    func testFallbackShellRetainsFormerTargetForRecovery() {
        var fallback = tab("fallback")
        fallback.formerTarget = hcTarget
        XCTAssertEqual(dead([fallback], proofs: proof([.hc])), [])
        fallback.status = .failed
        XCTAssertEqual(dead([fallback], proofs: proof([.hc])), [])
    }

    func testRegistryRechecksVisibilityAndConnectionAfterDecision() async throws {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let connecting = await world.open(World.prod, focus: false)
        let visible = await world.open(World.prod, focus: false)
        let gone = await world.open(World.prod, focus: false)
        let ids = DeadSessionPruner.deadIDs(sessions: await world.registry.snapshot().sessions,
                                            visibleSessionID: nil, discoveryProofs: [:], treeStore: HerdrTreeStore())
        XCTAssertEqual(ids, [connecting.id, visible.id, gone.id])
        _ = await world.registry.prepareFocus(connecting.id, overridesDisconnect: true)
        await world.registry.setVisibleSession(visible.id)
        let pruned = await world.registry.pruneDeadSessions(ids)
        XCTAssertEqual(pruned, [gone.id])
        let snapshot = await world.registry.snapshot()
        XCTAssertEqual(Set(snapshot.sessions.map(\.id)), [connecting.id, visible.id])
        XCTAssertEqual(snapshot.session(connecting.id)?.status, .connecting)
        let disconnected = await world.ensurer.disconnected
        XCTAssertEqual(disconnected, [gone.id])
    }

    func testRegistryKeepsReboundSessionAfterDecision() async throws {
        let world = World()
        _ = await world.registry.restore(connect: false)
        var old = hcTarget
        old.hcCoreId = "old-core"
        let session = await world.open(World.prod, old, focus: false)
        let store = HerdrTreeStore()
        record(store, rows: #"{"terminals":[]}"#, serverID: World.prod.id)
        let proof = ServerDiscoveryProof(succeededManagers: [.hc], liveTargets: [], hostCoreID: "core")
        let ids = DeadSessionPruner.deadIDs(sessions: [session], visibleSessionID: nil,
                                            discoveryProofs: [World.prod.id: proof], treeStore: store)
        XCTAssertEqual(ids, [session.id])
        let rebound = await world.open(World.prod, hcTarget, focus: false)
        XCTAssertEqual(rebound.id, session.id)
        XCTAssertNotEqual(rebound.bindingGeneration, session.bindingGeneration)
        let pruned = await world.registry.pruneDeadSessions(ids, expectedBindingGenerations: [
            session.id: session.bindingGeneration
        ])
        XCTAssertTrue(pruned.isEmpty)
        let kept = await world.registry.snapshot().session(session.id)
        XCTAssertEqual(kept?.target, hcTarget)
    }

    func testRegistryKeepsUserDisconnectedSessionFocusedAfterDecision() async throws {
        let world = World()
        _ = await world.registry.restore(connect: false)
        let first = await world.open(World.prod, tmuxTarget, focus: false)
        await world.registry.disconnect(first.id)
        let other = await world.open(World.prod, focus: false)
        _ = await world.registry.prepareFocus(other.id, overridesDisconnect: true)
        await world.registry.setVisibleSession(other.id)
        let oldSnapshot = await world.registry.snapshot()
        let before = try XCTUnwrap(oldSnapshot.session(first.id))
        XCTAssertTrue(before.userDisconnected)
        let proofs = [World.prod.id: ServerDiscoveryProof(succeededManagers: [.tmux], liveTargets: [])]
        let ids = DeadSessionPruner.deadIDs(sessions: [before], visibleSessionID: other.id,
                                            discoveryProofs: proofs, treeStore: HerdrTreeStore())
        XCTAssertEqual(ids, [first.id])
        let focused = await world.registry.prepareFocus(first.id, overridesDisconnect: false)
        XCTAssertEqual(focused?.status, .disconnected)
        XCTAssertEqual(focused?.userDisconnected, true)
        XCTAssertEqual(focused?.bindingGeneration, before.bindingGeneration)
        XCTAssertEqual(focused?.focusGeneration, before.focusGeneration + 1)
        let pruned = await world.registry.pruneDeadSessions(ids, expectedBindingGenerations: [
            first.id: before.bindingGeneration
        ], expectedFocusGenerations: [first.id: before.focusGeneration])
        XCTAssertTrue(pruned.isEmpty)
        let kept = await world.registry.snapshot().session(first.id)
        XCTAssertNotNil(kept)
        // A subsequent focus on the same ID still invalidates old decisions.
        let focusedAgain = await world.registry.prepareFocus(first.id, overridesDisconnect: false)
        XCTAssertEqual(focusedAgain?.focusGeneration, before.focusGeneration + 2)
    }

    func testRestoredBareShellsPruneAndPersistInOneBatch() async throws {
        let layout = TerminalWorkspaceLayout(tabs: [
            .init(id: "bare1", serverId: World.prod.id, title: "Shell"),
            .init(id: "bare2", serverId: World.prod.id, title: "Shell"),
            .init(id: "offline", serverId: World.prod.id, title: "Remote", remoteTarget: tmuxTarget),
            .init(id: "placeholder", serverId: World.prod.id, title: "Placeholder", isPlaceholder: true),
            .init(id: "fallback", serverId: World.prod.id, title: "Fallback", formerTarget: hcTarget)
        ], activeSessionId: "bare1")
        let world = World(layout: layout)
        _ = await world.registry.restore(connect: false)
        let ids = DeadSessionPruner.deadIDs(sessions: await world.registry.snapshot().sessions,
                                            visibleSessionID: nil, discoveryProofs: [:], treeStore: HerdrTreeStore())
        let pruned = await world.registry.pruneDeadSessions(ids.union(["fallback"]))
        XCTAssertEqual(pruned, ["bare1", "bare2"])
        await world.registry.flushPersistence()
        let saved = await world.workspace.layout
        XCTAssertEqual(saved?.tabs.map(\.id), ["offline", "placeholder", "fallback"])
        XCTAssertEqual(saved?.tabs.first { $0.id == "fallback" }?.formerTarget, hcTarget)
        XCTAssertEqual(saved?.activeSessionId, "offline")
        let saves = await world.workspace.saves
        XCTAssertEqual(saves, 1)
    }
}
