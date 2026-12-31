import AppCore
import Sessions
import ShinModels
import XCTest

final class HerdrTreeStoreTests: XCTestCase {
    private let root = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core1")
    private let base = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1"}]}"#)
    private let fresh = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1"},{"address":"peer/t2","parent":"t1","status":"working"},{"address":"t3","parent":"t1","status":"blocked"}]}"#)

    func testOldAttachAndListCannotUndoNewerViewerSnapshot() {
        let store = HerdrTreeStore()
        let attach = store.beginEpoch()
        let discovery = store.beginEpoch()
        let viewer = store.beginEpoch()
        store.record(rows: fresh, for: root, serverID: "s1", source: .helpersViewer, startedEpoch: viewer)
        store.record(rows: base, for: root, serverID: "s1", source: .attachCheck, startedEpoch: attach)
        store.record(rows: base, for: root, serverID: "s1", source: .discoveryRead, startedEpoch: discovery)
        XCTAssertEqual(store.snapshot(for: root, serverID: "s1")?.rows, fresh)
        XCTAssertEqual(store.snapshot(for: root, serverID: "s1")?.epoch, viewer)
    }

    func testSameAddressAcrossTwoServersNeverCollides() {
        let store = HerdrTreeStore()
        let unknown = RemoteSessionTarget(manager: .hc, name: "t1")
        store.record(rows: base, for: unknown, serverID: "s1", source: .attachCheck, startedEpoch: store.beginEpoch())
        store.record(rows: fresh, for: unknown, serverID: "s2", source: .attachCheck, startedEpoch: store.beginEpoch())
        XCTAssertEqual(store.snapshot(for: unknown, serverID: "s1")?.rows, base)
        XCTAssertEqual(store.snapshot(for: unknown, serverID: "s2")?.rows, fresh)
        store.record(rows: fresh, for: root, serverID: "s1", source: .discoveryRead, startedEpoch: store.beginEpoch())
        XCTAssertEqual(store.snapshot(for: unknown, serverID: "s1")?.rows, fresh)
        XCTAssertEqual(store.snapshot(for: root, serverID: "s1")?.rows, fresh)
        XCTAssertNil(store.snapshot(for: root, serverID: "other"))
    }

    func testSavedAttachCoreCannotReplaceNegotiatedCore() {
        let store = HerdrTreeStore()
        store.record(rows: fresh, for: root, serverID: "s1", source: .discoveryRead, startedEpoch: store.beginEpoch())
        var replaced = root
        replaced.hcCoreId = "core2"
        store.record(rows: base, for: replaced, serverID: "s1", source: .helpersViewer, startedEpoch: store.beginEpoch())
        store.record(rows: fresh, for: root, serverID: "s1", source: .attachCheck, startedEpoch: store.beginEpoch())
        XCTAssertNil(store.snapshot(for: root, serverID: "s1"))
        XCTAssertEqual(store.snapshot(for: replaced, serverID: "s1")?.rows, base)
    }

    func testRepeatedFailuresFenceDelayedSuccessfulReplies() {
        let store = HerdrTreeStore()
        store.record(rows: fresh, for: root, serverID: "s1", source: .discoveryRead, startedEpoch: store.beginEpoch())
        store.markStale(for: root, serverID: "s1", startedEpoch: store.beginEpoch())
        let delayed = store.beginEpoch()
        store.markStale(for: root, serverID: "s1", startedEpoch: store.beginEpoch())
        store.record(rows: base, for: root, serverID: "s1", source: .discoveryRead, startedEpoch: delayed)
        XCTAssertEqual(store.snapshot(for: root, serverID: "s1")?.isStale, true)
        XCTAssertEqual(store.snapshot(for: root, serverID: "s1")?.rows, fresh)
    }

    func testPushHintNeverFabricatesOrDeletesTopology() {
        let store = HerdrTreeStore()
        store.record(rows: fresh, for: root, serverID: "s1", source: .discoveryRead, startedEpoch: store.beginEpoch())
        let hints = HcProvider.parseListJSON(#"{"terminals":[{"address":"peer/t2","parent":"t99","state":"finished","status":"blocked"},{"address":"t99","parent":"t1","status":"blocked"}]}"#)
        store.record(rows: hints, for: root, serverID: "s1", source: .pushHint, startedEpoch: store.beginEpoch())
        let rows = store.snapshot(for: root, serverID: "s1")?.rows
        XCTAssertEqual(rows?.map(\.address), fresh.map(\.address))
        XCTAssertEqual(rows?.map(\.parent), fresh.map(\.parent))
        XCTAssertEqual(rows?.map(\.state), fresh.map(\.state))
        XCTAssertEqual(rows?.first { $0.address == "peer/t2" }?.activity, "blocked")
        store.record(rows: hints, for: root, serverID: "s2", source: .pushHint, startedEpoch: store.beginEpoch())
        XCTAssertNil(store.snapshot(for: root, serverID: "s2"))
    }
}
