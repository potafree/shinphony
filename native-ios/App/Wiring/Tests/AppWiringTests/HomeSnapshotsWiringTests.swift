import AppCore
import AppWiring
import Foundation
import HomeUI
import Inventory
import ShinModels
import XCTest

/// TF 235 (W2, #811) criterion 1: the Wave 2 app adapter stores and reads Home snapshots under the canonical
/// `HomeSnapshotKey`, so `hc`/`tmux`/`rex` cards and a bare shell all hit, a close & reopen with a fresh
/// open-session UUID still finds the target's snapshot, a pre-#810 file stored under the bare UUID still resolves,
/// and the synchronous hot cache fills `HomeListInput.snapshotTimes`.
@MainActor
final class HomeSnapshotsWiringTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.local", port: 22, username: "me")

    private func makeStore() -> (SessionSnapshotStore, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("tf235-snapshots-\(UUID().uuidString)")
        return (SessionSnapshotStore(directory: directory), directory)
    }

    func testHcTmuxAndRexSnapshotsRoundTripByTargetIdentityAndFallbackToLegacyUUID() async throws {
        let (store, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let when = Date(timeIntervalSince1970: 1_800_000_000)

        let hc = RemoteSessionTarget(manager: .hc, name: "t2sh", hcSpace: "Shinphony")
        let tmux = RemoteSessionTarget(manager: .tmux, name: "main")
        let rex = RemoteSessionTarget(manager: .rex, name: "sp-1")
        let sessions = [
            OpenSession(id: "uuid-hc", serverID: "s1", title: "t2sh", target: hc),
            OpenSession(id: "uuid-tmux", serverID: "s1", title: "main", target: tmux),
            OpenSession(id: "uuid-rex", serverID: "s1", title: "sp-1", target: rex),
            OpenSession(id: "uuid-shell", serverID: "s1", title: "zsh", status: .connected),
        ]
        // The app adapter writes each snapshot under the canonical key.
        for session in sessions {
            await store.save(
                Data("jpeg-\(session.id)".utf8),
                sessionId: HomeSnapshotWiring.key(for: session), capturedAt: when)
        }

        let snapshot = RegistrySnapshot(sessions: sessions, activeID: "uuid-hc")
        let tree = HomeTree.build(servers: [studio], snapshot: snapshot, discovered: [:])
        var input = HomeListInput(
            entries: [], tree: tree,
            recentCandidates: HomeTree.recentCandidates(snapshot: snapshot, tree: tree, needsYouIds: []),
            now: when, compact: true)
        input.layout = .cards
        input.cardMetrics = .phone(accessibility: false)
        let cards = HomeListSnapshot.build(input).sections.flatMap(\.items).compactMap(\.card)
        XCTAssertEqual(cards.count, 4, "hc, tmux, rex and a bare shell are four Continue Working cards")

        let provider = HomeSessionSnapshots(store: store)
        for session in sessions {
            provider.register(sessionID: session.id, key: HomeSnapshotWiring.key(for: session))
        }
        var hits = 0
        for card in cards where await provider.snapshot(for: card.snapshotKey) != nil {
            hits += 1
        }
        XCTAssertEqual(hits, 4, "every card's canonical snapshotKey hits the store (4/4)")

        // A close & reopen hands out a fresh UUID; the target identity is unchanged, so the snapshot still reads.
        let reopened = OpenSession(id: "uuid-hc-2", serverID: "s1", title: "t2sh", target: hc)
        XCTAssertEqual(HomeSnapshotWiring.key(for: reopened), HomeSnapshotWiring.key(for: sessions[0]))
        let reopenedSnapshot = await provider.snapshot(for: HomeSnapshotWiring.key(for: reopened))
        let reopenedHit = try XCTUnwrap(reopenedSnapshot)
        XCTAssertEqual(reopenedHit.data, Data("jpeg-uuid-hc".utf8))

        // A pre-#810 file lives under the open-session UUID for a target key; the registered id resolves it.
        let legacyTarget = RemoteSessionTarget(manager: .hc, name: "legacy", hcSpace: "Shinphony")
        let legacyKey = HomeSnapshotKey.resolve(serverID: "s1", target: legacyTarget, sessionID: "uuid-legacy")
        await store.save(Data("legacy-hc".utf8), sessionId: "uuid-legacy", capturedAt: when)
        provider.register(sessionID: "uuid-legacy", key: legacyKey)
        let legacyHit = await provider.snapshot(for: legacyKey)
        XCTAssertEqual(legacyHit?.data, Data("legacy-hc".utf8), "the bare UUID file still resolves")

        // A pre-#810 bare shell file is named with the bare UUID; the card key "tab:tab:<uuid>" resolves it too.
        await store.save(Data("legacy-shell".utf8), sessionId: "uuid-old-shell", capturedAt: when)
        let shellHit = await provider.snapshot(for: "tab:tab:uuid-old-shell")
        XCTAssertEqual(shellHit?.data, Data("legacy-shell".utf8), "the tab key falls back to the bare UUID")

        // The hot cache fills the synchronous snapshotTimes map and stays bounded.
        let cache = HomeSnapshotHotCache(limit: 12)
        cache.store(Data("hot".utf8), capturedAt: when, key: "target:s1/hc:t2sh", sessionID: "uuid-hc")
        XCTAssertEqual(cache.times["target:s1/hc:t2sh"], when)
        XCTAssertEqual(cache.times["uuid-hc"], when)
        for index in 0 ..< 30 {
            cache.store(Data(), capturedAt: when, key: "key-\(index)", sessionID: "session-\(index)")
        }
        XCTAssertLessThanOrEqual(cache.count, 12, "the hot cache keeps the newest 12 entries")
    }
}
