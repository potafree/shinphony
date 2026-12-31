import Foundation
import ShinModels
import XCTest
@testable import ShinStore

/// Phase 2 (#835) criterion: the ordered Home pin document survives a restart, U16 background keep-alive never
/// creates a pin, and a corrupted / unknown-version value is reported and never overwritten.
final class HomePinStoreTests: XCTestCase {
    private func key(_ server: String, _ identity: String) -> HomeTargetKey {
        HomeTargetKey(serverID: server, identity: identity)
    }

    private func eight() -> [HomePinRecord] {
        [
            HomePinRecord(key: key("s1", "hc:1"), source: .hostHC, rank: 0, shortTitle: "hc one"),
            HomePinRecord(key: key("s1", "hc:2"), source: .hostHC, rank: 1, shortTitle: "hc two"),
            HomePinRecord(key: key("s1", "hc:3"), source: .hostHC, rank: 2, shortTitle: "hc three"),
            HomePinRecord(key: key("s1", "hc:4"), source: .hostHC, rank: 3, shortTitle: "hc four"),
            HomePinRecord(key: key("s1", "tmux:1"), source: .local, rank: 4, shortTitle: "tmux one"),
            HomePinRecord(key: key("s1", "tmux:2"), source: .local, rank: 5, shortTitle: "tmux two"),
            HomePinRecord(key: key("s2", "rex:1"), source: .local, rank: 6, shortTitle: "rex one"),
            HomePinRecord(key: key("s2", "rex:2"), source: .local, rank: 7, shortTitle: "rex two"),
        ]
    }

    func testRestartKeepsOrder() async throws {
        let backend = InMemoryDefaultsBackend()
        let first = HomePinStore(store: DefaultsStore(backend: backend))
        for expected in eight() {
            try await first.set(expected.key, desired: true, source: expected.source, shortTitle: expected.shortTitle)
        }
        // A new store on the same backend is a restart.
        let second = HomePinStore(store: DefaultsStore(backend: backend))
        let read = await second.read()
        XCTAssertFalse(read.unreadable)
        XCTAssertEqual(read.records.map(\.shortTitle), eight().map(\.shortTitle), "the person's order survives a restart")
        XCTAssertEqual(read.records.map(\.rank), Array(0..<8))
        XCTAssertEqual(read.records.map(\.key), eight().map(\.key))

        // Unpin only the third target: order and the other records are untouched.
        try await second.set(key("s1", "hc:3"), desired: false, source: .hostHC, shortTitle: "hc three")
        let after = await HomePinStore(store: DefaultsStore(backend: backend)).read()
        XCTAssertEqual(after.records.map(\.shortTitle), eight().map(\.shortTitle).filter { $0 != "hc three" })
        XCTAssertFalse(after.records.contains { $0.key == key("s1", "hc:3") })
    }

    func testU16CreatesNoPins() async throws {
        let backend = InMemoryDefaultsBackend()
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        try await store.write(
            BackgroundKeepAliveSettings(scope: .pinned), to: DefaultsKeys.backgroundKeepAliveSettings, receipt: receipt)

        let pins = HomePinStore(store: store)
        let read = await pins.read()
        XCTAssertTrue(read.records.isEmpty, "a U16 keep-alive setting never becomes a pin")
        XCTAssertFalse(read.unreadable)
        let stored = await backend.value(forKey: DefaultsKeys.homePins.storedName)
        XCTAssertNil(stored, "reading U16 must not create the homePins key")
    }

    func testUnreadableValueIsPreserved() async throws {
        for damaged in ["{broken", "{\"version\":9,\"records\":[]}", "[]"] {
            let backend = InMemoryDefaultsBackend(values: [DefaultsKeys.homePins.storedName: .string(damaged)])
            let pins = HomePinStore(store: DefaultsStore(backend: backend))
            let read = await pins.read()
            XCTAssertTrue(read.unreadable, damaged)
            XCTAssertTrue(read.records.isEmpty, damaged)

            do {
                try await pins.set(key("s1", "hc:1"), desired: true, source: .hostHC, shortTitle: "hc one")
                XCTFail("an unreadable document was overwritten: \(damaged)")
            } catch {
                XCTAssertEqual(
                    error as? DefaultsStoreError, .unreadableValueIsProtected("shinphony.homePins.v1"), damaged)
            }
            let stored = await backend.value(forKey: DefaultsKeys.homePins.storedName)
            XCTAssertEqual(stored, .string(damaged), "the original value is retained")
        }
    }
}
