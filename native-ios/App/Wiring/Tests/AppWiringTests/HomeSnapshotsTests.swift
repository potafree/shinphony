import AppCore
import AppWiring
import Foundation
import HomeUI
import XCTest

/// R2a (#670 item 8): Home's snapshot cards read the real `SessionSnapshotStore` (R2c), keyed by the open session.
final class HomeSnapshotsTests: XCTestCase {
    func testReadsTheStoreUnderTheOpenSessionId() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("r2a-snapshots-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SessionSnapshotStore(directory: directory)
        let when = Date(timeIntervalSince1970: 1_800_000_000)
        await store.save(Data([0xFF, 0xD8, 0xFF, 0x01]), sessionId: "open-1", capturedAt: when)
        let provider = HomeSessionSnapshots(store: store)
        let found = await provider.snapshot(for: "tab:open-1")
        XCTAssertEqual(found?.data, Data([0xFF, 0xD8, 0xFF, 0x01]))
        XCTAssertEqual(found?.capturedAt, when)
        let missing = await provider.snapshot(for: "tab:open-2")
        XCTAssertNil(missing)
    }
}
