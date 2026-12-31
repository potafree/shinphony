import AppWiring
import Foundation
import Inventory
import ShinModels
import ShinStore
import XCTest

/// Phase 2 (#835) criterion: an `hc` unpin wins over a stale tab reply, a partial / failed read never deletes a
/// local pin, and a target whose name was reused does not inherit the old bookmark.
final class HomePinServiceTests: XCTestCase {
    private actor Recorder {
        private(set) var calls: [(HomeTargetKey, Bool)] = []
        func record(_ key: HomeTargetKey, _ desired: Bool) { calls.append((key, desired)) }
    }

    /// Holds the first host write in flight so a second one can observe the dedupe.
    private actor WriteGate {
        private var started = false
        private var startWaiters: [CheckedContinuation<Void, Never>] = []
        private var releaseContinuation: CheckedContinuation<Void, Never>?

        func arrive() async {
            started = true
            for waiter in startWaiters { waiter.resume() }
            startWaiters = []
            await withCheckedContinuation { releaseContinuation = $0 }
        }

        func waitForStarted() async {
            if started { return }
            await withCheckedContinuation { startWaiters.append($0) }
        }

        func release() {
            releaseContinuation?.resume()
            releaseContinuation = nil
        }
    }

    private func makePinned() -> PinnedTargetStore {
        PinnedTargetStore(store: HomePinStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
    }

    func testRemoteUnpinBeatsStaleTab() async throws {
        let pinned = makePinned()
        let key = HomeTargetKey(serverID: "s1", identity: "hc:agent")
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        try await pinned.set(key, desired: true, source: .hostHC, shortTitle: "agent", now: t0)

        let recorder = Recorder()
        let service = HomePinService(local: pinned, remoteWriter: { key, desired in
            await recorder.record(key, desired)
        })
        let outcome = await service.set(key, source: .hostHC, desired: false, shortTitle: "agent", now: t1)
        XCTAssertEqual(outcome, .applied)
        let unpinned = await service.isPinned(key)
        XCTAssertFalse(unpinned)

        // A stale tab reply (its read began before the write) still claims the pin: it must be discarded.
        await service.applyHostRead(serverID: "s1", pinnedIdentities: [key.identity], observedAt: t0)
        let afterStale = await service.isPinned(key)
        XCTAssertFalse(afterStale, "a stale tab reply cannot revive a removed hc pin")

        let calls = await recorder.calls
        XCTAssertEqual(calls.count, 1, "the remote write is issued exactly once")
        XCTAssertEqual(calls.first?.1, false)
    }

    func testPartialReadKeepsPins() async throws {
        let pinned = makePinned()
        let t0 = Date(timeIntervalSince1970: 1_000)
        let t1 = Date(timeIntervalSince1970: 2_000)
        let tmux = HomeTargetKey(serverID: "s1", identity: "tmux:1")
        let hc = HomeTargetKey(serverID: "s1", identity: "hc:1")
        try await pinned.set(tmux, desired: true, source: .local, shortTitle: "team", now: t0)
        try await pinned.set(hc, desired: true, source: .hostHC, shortTitle: "agent", now: t0)

        let service = HomePinService(local: pinned, remoteWriter: nil)
        // The hc provider failed or was not probed: membership is unknown, expressed as nil.
        await service.applyHostRead(serverID: "s1", pinnedIdentities: nil, observedAt: t1)
        var keys = Set(await service.records().map(\.key))
        XCTAssertEqual(keys, [tmux, hc], "a partial read removes nothing")

        // A successful read that lists the pin also keeps both; a local tmux pin is never touched by an hc read.
        await service.applyHostRead(serverID: "s1", pinnedIdentities: [hc.identity], observedAt: t1)
        keys = Set(await service.records().map(\.key))
        XCTAssertEqual(keys, [tmux, hc])
    }

    func testReusedNameCannotAttach() async throws {
        let old = RemoteSessionTarget(manager: .tmux, name: "team", sessionId: "$1", serverPid: 100, sessionCreated: 1_000)
        let rebuilt = RemoteSessionTarget(manager: .tmux, name: "team", sessionId: "$1", serverPid: 100, sessionCreated: 2_000)
        XCTAssertNotEqual(old.identity, rebuilt.identity, "a rebuilt tmux session has a new identity")

        let record = HomePinRecord(
            key: HomeTargetKey(serverID: "s1", identity: old.identity), source: .local, rank: 0, shortTitle: "team")
        let server = ServerProfile(id: "s1", name: "Studio", host: "s1.example", port: 22, username: "me")
        let tree = ConversationTree(machines: [TreeMachine(
            server: server, connected: true, stateLabel: "Connected",
            groups: [TreeGroup(id: "tmux:team", label: "team", kind: .tmuxSession, conversations: [
                TreeConversation(id: "\(rebuilt.identity):w0", title: "team", target: rebuilt),
            ])])])
        XCTAssertTrue(
            HomePinIndex.build(tree: tree, records: [record]).isEmpty,
            "a target with the same name but a new instance does not inherit the bookmark")

        // The service only ever attaches by the exact key, never by name.
        let pinned = makePinned()
        try await pinned.set(record.key, desired: true, source: .local, shortTitle: "team", now: nil)
        let service = HomePinService(local: pinned, remoteWriter: nil)
        let rebuiltKey = rebuilt.homePinKey(serverID: "s1")
        let attached = await service.isPinned(rebuiltKey)
        XCTAssertFalse(attached)
    }

    /// A host read stores a human title, never the raw identity; and a duplicate host write while one is in flight
    /// is skipped (one remote call).
    func testApplyHostReadUsesHumanTitleAndInFlightDedupeSkipsDuplicateHostWrite() async throws {
        let key = HomeTargetKey(serverID: "s1", identity: "hc:agent")
        let t0 = Date(timeIntervalSince1970: 1_000)
        let readService = HomePinService(local: makePinned(), remoteWriter: nil)
        await readService.applyHostRead(
            serverID: "s1", pinnedIdentities: [key.identity], observedAt: t0,
            titles: [key.identity: "Astra coordinator"])
        let records = await readService.records()
        XCTAssertEqual(records.first?.shortTitle, "Astra coordinator")
        XCTAssertNotEqual(records.first?.shortTitle, key.identity, "never the raw identity")

        let recorder = Recorder()
        let gate = WriteGate()
        let service = HomePinService(local: makePinned(), remoteWriter: nil)
        let first = Task {
            await service.set(
                key, source: .hostHC, desired: true, shortTitle: "Astra coordinator",
                writer: { key, desired in
                    await recorder.record(key, desired)
                    await gate.arrive()
                })
        }
        await gate.waitForStarted()
        let second = await service.set(
            key, source: .hostHC, desired: true, shortTitle: "Astra coordinator",
            writer: { key, desired in await recorder.record(key, desired) })
        XCTAssertEqual(second, .skipped, "a duplicate host write while one is in flight is skipped")
        await gate.release()
        let firstOutcome = await first.value
        XCTAssertEqual(firstOutcome, .applied)
        let calls = await recorder.calls
        XCTAssertEqual(calls.count, 1, "the remote writer is called exactly once")
    }

    /// `HomeRouting` resolves a selection inside the row's own computer when it is known.
    func testHomeRoutingWithServerIDDisambiguatesIdenticalRawIds() {
        let targetA = RemoteSessionTarget(
            manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 100, hcSocket: "/tmp/hc.sock")
        let targetB = RemoteSessionTarget(
            manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 100, hcSocket: "/tmp/hc.sock")
        XCTAssertEqual(targetA.identity, targetB.identity)
        let serverA = ServerProfile(id: "s1", name: "A", host: "a.example", port: 22, username: "me")
        let serverB = ServerProfile(id: "s2", name: "B", host: "b.example", port: 22, username: "me")
        let tree = ConversationTree(machines: [
            TreeMachine(server: serverA, connected: true, stateLabel: "Connected", groups: [TreeGroup(
                id: "hc:a", label: "a", kind: .hcSpace,
                conversations: [TreeConversation(id: targetA.identity, title: "A", target: targetA)])]),
            TreeMachine(server: serverB, connected: true, stateLabel: "Connected", groups: [TreeGroup(
                id: "hc:b", label: "b", kind: .hcSpace,
                conversations: [TreeConversation(id: targetB.identity, title: "B", target: targetB)])]),
        ])
        XCTAssertEqual(
            HomeRouting.route(
                selection: targetA.identity, serverID: "s1", tree: tree, sessions: [], servers: [serverA, serverB]),
            .open(serverID: "s1", target: targetA))
        XCTAssertEqual(
            HomeRouting.route(
                selection: targetB.identity, serverID: "s2", tree: tree, sessions: [], servers: [serverA, serverB]),
            .open(serverID: "s2", target: targetB))
        // The unscoped route stays backwards compatible (first matching machine).
        XCTAssertEqual(
            HomeRouting.route(selection: targetA.identity, tree: tree, sessions: [], servers: [serverA, serverB]),
            .open(serverID: "s1", target: targetA))
    }
}
