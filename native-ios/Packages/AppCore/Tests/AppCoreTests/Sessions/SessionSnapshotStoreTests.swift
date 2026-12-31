import Foundation
import XCTest
@testable import AppCore

final class SessionSnapshotStoreTests: XCTestCase {
    private var directories: [URL] = []

    override func tearDown() {
        for directory in directories {
            try? FileManager.default.removeItem(at: directory)
        }
        directories.removeAll()
        super.tearDown()
    }

    private func makeDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("session-snapshots-\(UUID().uuidString)", isDirectory: true)
        directories.append(directory)
        return directory
    }

    private func jpeg(_ marker: String) -> Data {
        Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data(marker.utf8)
    }

    func testSaveLoadRemoveRoundTrip() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let capturedAt = Date(timeIntervalSinceReferenceDate: 800_000_000.25)
        let data = jpeg("session-1")

        await store.save(data, sessionId: "session-1", capturedAt: capturedAt)
        let loaded = await store.load(sessionId: "session-1")
        XCTAssertEqual(loaded?.data, data)
        XCTAssertEqual(loaded?.capturedAt.timeIntervalSinceReferenceDate ?? 0,
                       capturedAt.timeIntervalSinceReferenceDate, accuracy: 0.001)
        let missing = await store.load(sessionId: "never-seen")
        XCTAssertNil(missing)

        await store.remove(sessionId: "session-1")
        let removed = await store.load(sessionId: "session-1")
        XCTAssertNil(removed)
    }

    func testSaveReplacesSameSessionAndUpdatesTimestamp() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let first = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let second = Date(timeIntervalSinceReferenceDate: 800_000_123)
        await store.save(jpeg("first"), sessionId: "same", capturedAt: first)
        await store.save(jpeg("second"), sessionId: "same", capturedAt: second)
        let loaded = await store.load(sessionId: "same")
        XCTAssertEqual(loaded?.data, jpeg("second"))
        XCTAssertEqual(loaded?.capturedAt.timeIntervalSinceReferenceDate ?? 0,
                       second.timeIntervalSinceReferenceDate, accuracy: 0.001)
    }

    func testLRUEvictsTheOldestAtTheFiftyFirstEntry() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for index in 0 ..< 50 {
            await store.save(jpeg("entry-\(index)"), sessionId: "s\(index)",
                             capturedAt: origin.addingTimeInterval(Double(index)))
        }
        await store.save(jpeg("entry-50"), sessionId: "s50", capturedAt: origin.addingTimeInterval(50))

        let oldest = await store.load(sessionId: "s0")
        XCTAssertNil(oldest)
        let second = await store.load(sessionId: "s1")
        XCTAssertNotNil(second)
        let newest = await store.load(sessionId: "s50")
        XCTAssertEqual(newest?.data, jpeg("entry-50"))

        let snapshotFiles = try? FileManager.default.contentsOfDirectory(atPath: directory.path)
            .filter { $0.hasSuffix(".jpg") }
        XCTAssertEqual(snapshotFiles?.count, 50)
    }

    func testLoadingAnEntryRefreshesItsLRUOrder() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        for index in 0 ..< 50 {
            await store.save(jpeg("entry-\(index)"), sessionId: "s\(index)",
                             capturedAt: origin.addingTimeInterval(Double(index)))
        }
        let touched = await store.load(sessionId: "s0")
        XCTAssertEqual(touched?.data, jpeg("entry-0"))
        await store.save(jpeg("entry-50"), sessionId: "s50", capturedAt: origin.addingTimeInterval(50))

        let kept = await store.load(sessionId: "s0")
        XCTAssertNotNil(kept)
        let evicted = await store.load(sessionId: "s1")
        XCTAssertNil(evicted)
        let newest = await store.load(sessionId: "s50")
        XCTAssertNotNil(newest)
    }

    func testLRUEvictsWhenTotalExceedsThirtyMegabytes() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_000)
        let oneMiB = Data(repeating: 0x5A, count: 1024 * 1024)
        for index in 0 ..< 32 {
            await store.save(oneMiB, sessionId: "big\(index)",
                             capturedAt: origin.addingTimeInterval(Double(index)))
        }

        let first = await store.load(sessionId: "big0")
        XCTAssertNil(first)
        let second = await store.load(sessionId: "big1")
        XCTAssertNil(second)
        let third = await store.load(sessionId: "big2")
        XCTAssertNotNil(third)
        let newest = await store.load(sessionId: "big31")
        XCTAssertNotNil(newest)

        var loadedCount = 0
        var totalBytes = 0
        for index in 0 ..< 32 {
            if let loaded = await store.load(sessionId: "big\(index)") {
                loadedCount += 1
                totalBytes += loaded.data.count
            }
        }
        XCTAssertEqual(loadedCount, 30)
        XCTAssertLessThanOrEqual(totalBytes, 30 * 1024 * 1024)
    }

    /// #680/P2-2: `load(...)` wrote `index.json` atomically on every read (N writes per Home render).
    func testTenLoadsWriteIndexZeroTimes() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_600)
        for index in 0..<10 {
            await store.save(jpeg("entry-\(index)"), sessionId: "s\(index)",
                             capturedAt: origin.addingTimeInterval(Double(index)))
        }
        let writesAfterSaves = await store.indexWriteCount
        for index in 0..<10 {
            _ = await store.load(sessionId: "s\(index)")
        }
        let writesAfterLoads = await store.indexWriteCount
        XCTAssertEqual(writesAfterLoads, writesAfterSaves, "a read updates the LRU order in memory, never on disk")
    }

    /// #680: the in-memory LRU order is persisted by `flushIndex()` so it survives a relaunch.
    func testOrderPersistsAfterFlushIndex() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_700)
        for index in 0..<50 {
            await store.save(jpeg("entry-\(index)"), sessionId: "s\(index)",
                             capturedAt: origin.addingTimeInterval(Double(index)))
        }
        _ = await store.load(sessionId: "s0")
        await store.flushIndex()

        let reloaded = SessionSnapshotStore(directory: directory)
        await reloaded.save(jpeg("entry-50"), sessionId: "s50", capturedAt: origin.addingTimeInterval(50))
        let evicted = await reloaded.load(sessionId: "s1")
        XCTAssertNil(evicted, "s1 was the least recently used after s0 was read")
        let kept = await reloaded.load(sessionId: "s0")
        XCTAssertNotNil(kept, "the read order survived the relaunch")
    }

    func testCorruptIndexRebuildsFromFilesWithoutCrashing() async throws {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let firstDate = Date(timeIntervalSinceReferenceDate: 800_000_111.5)
        let secondDate = Date(timeIntervalSinceReferenceDate: 800_000_222.75)
        await store.save(jpeg("first"), sessionId: "alpha", capturedAt: firstDate)
        await store.save(jpeg("second"), sessionId: "beta", capturedAt: secondDate)

        let indexURL = directory.appendingPathComponent("index.json")
        try Data("{not json".utf8).write(to: indexURL)

        let recovered = SessionSnapshotStore(directory: directory)
        let alpha = await recovered.load(sessionId: "alpha")
        XCTAssertEqual(alpha?.data, jpeg("first"))
        XCTAssertEqual(alpha?.capturedAt.timeIntervalSinceReferenceDate ?? 0,
                       firstDate.timeIntervalSinceReferenceDate, accuracy: 1.0)
        let beta = await recovered.load(sessionId: "beta")
        XCTAssertEqual(beta?.data, jpeg("second"))
        XCTAssertEqual(beta?.capturedAt.timeIntervalSinceReferenceDate ?? 0,
                       secondDate.timeIntervalSinceReferenceDate, accuracy: 1.0)
        let repaired = try Data(contentsOf: indexURL)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(with: repaired))
    }

    func testCorruptIndexRebuildsWhenItHoldsInvalidMetadata() async throws {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let capturedAt = Date(timeIntervalSinceReferenceDate: 800_000_333)
        await store.save(jpeg("payload"), sessionId: "session/with:odd chars", capturedAt: capturedAt)

        let indexURL = directory.appendingPathComponent("index.json")
        try Data("[]".utf8).write(to: indexURL)
        let recovered = SessionSnapshotStore(directory: directory)
        let loaded = await recovered.load(sessionId: "session/with:odd chars")
        XCTAssertEqual(loaded?.data, jpeg("payload"))
        XCTAssertEqual(loaded?.capturedAt.timeIntervalSinceReferenceDate ?? 0,
                       capturedAt.timeIntervalSinceReferenceDate, accuracy: 1.0)
    }

    func testConcurrentSavesOfOneHundredSnapshotsDoNotRace() async {
        let directory = makeDirectory()
        let store = SessionSnapshotStore(directory: directory)
        let origin = Date(timeIntervalSinceReferenceDate: 800_000_400)
        await withTaskGroup(of: Void.self) { group in
            for index in 0 ..< 100 {
                group.addTask {
                    let data = Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data("concurrent-\(index)".utf8)
                    await store.save(data, sessionId: "c\(index)",
                                     capturedAt: origin.addingTimeInterval(Double(index)))
                }
            }
        }

        var found = 0
        for index in 0 ..< 100 {
            if let loaded = await store.load(sessionId: "c\(index)") {
                found += 1
                XCTAssertEqual(loaded.data, jpeg("concurrent-\(index)"))
            }
        }
        XCTAssertEqual(found, 50)
        XCTAssertNoThrow(try JSONSerialization.jsonObject(
            with: Data(contentsOf: directory.appendingPathComponent("index.json"))))
    }
}
