import AppCore
import Foundation
import ShinModels
import ShinStore
import XCTest

private actor MemoryBackend: DefaultsBackend {
    private var values: [String: DefaultsValue] = [:]

    init() {}

    func value(forKey key: String) -> DefaultsValue? { values[key] }

    func storedKeys() -> [String] { Array(values.keys) }

    func set(_ value: DefaultsValue, forKey key: String, receipt: MigrationReceipt) {
        values[key] = value
    }

    func removeValue(forKey key: String, receipt: MigrationReceipt) {
        values.removeValue(forKey: key)
    }


}

final class UnreadStoreTests: XCTestCase {
    func testUnreadRoundTripSurvivesReload() async {
        let backend = MemoryBackend()
        let store = DefaultsStore(backend: backend)
        let unread = AgentUnreadStore(store: store)
        let stamp = Date(timeIntervalSince1970: 1763200123.456)

        await unread.save(["c_new": stamp, "c_old": Date(timeIntervalSince1970: 1763200000)])
        let loaded = await unread.load()

        XCTAssertEqual(loaded["c_new"], Date(timeIntervalSince1970: 1763200123))
        XCTAssertEqual(loaded["c_old"], Date(timeIntervalSince1970: 1763200000))
        let directRead = await store.read(DefaultsKeys.agentsLastSeen)
        XCTAssertEqual(directRead.value, .object(["c_new": .int(1763200123), "c_old": .int(1763200000)]))
    }

    func testUnreadBoundedAt500MostRecent() async {
        let backend = MemoryBackend()
        let store = DefaultsStore(backend: backend)
        let unread = AgentUnreadStore(store: store)
        var entries: [String: Date] = [:]
        for index in 0..<505 {
            entries["c_\(index)"] = Date(timeIntervalSince1970: TimeInterval(1763200000 + index))
        }

        await unread.save(entries)
        let loaded = await unread.load()

        XCTAssertEqual(loaded.count, 500)
        XCTAssertNil(loaded["c_0"])
        XCTAssertNil(loaded["c_4"])
        XCTAssertNotNil(loaded["c_5"])
        XCTAssertNotNil(loaded["c_504"])
    }

    func testUnreadDisabledLoadsAndSavesNothing() async {
        let backend = MemoryBackend()
        let store = DefaultsStore(backend: backend)
        let unread = AgentUnreadStore.disabled(store: store)

        await unread.save(["c_1": Date(timeIntervalSince1970: 1763200000)])
        let loaded = await unread.load()

        XCTAssertTrue(loaded.isEmpty)
        let keysAfterDisabled = await backend.storedKeys()
        XCTAssertTrue(keysAfterDisabled.isEmpty)
    }

    func testUnreadAbsentLoadsEmptyAndGarbageLoadsEmpty() async {
        let backend = MemoryBackend()
        let store = DefaultsStore(backend: backend)
        let unread = AgentUnreadStore(store: store)
        let absentLoaded = await unread.load()
        XCTAssertTrue(absentLoaded.isEmpty)

        let receipt = await store.migrationRead().receipt
        try? await store.write(JSONValue.string("not-a-map"), to: DefaultsKeys.agentsLastSeen, receipt: receipt)
        let garbageLoaded = await unread.load()
        XCTAssertTrue(garbageLoaded.isEmpty)
    }
}
