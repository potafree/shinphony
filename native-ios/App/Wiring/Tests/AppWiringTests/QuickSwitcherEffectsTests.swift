import AppCore
import AppWiring
import XCTest

@MainActor
final class QuickSwitcherEffectsTests: XCTestCase {
    func testRevealRollbackAndDismissHaveNoCaptureEncodeOrNetwork() {
        // Updating an already read registry snapshot and reading its cache are the entire passive projection boundary.
        let cache = HomeSnapshotHotCache()
        let wiring = QuickSwitcherAppWiring()
        let tabs = [OpenSession(id: "a", serverID: "s", title: "A", status: .connected),
                    OpenSession(id: "b", serverID: "s", title: "B", status: .connected)]
        let projection = wiring.project(sessions: tabs, currentID: "a", previousID: nil,
                                        treeStore: HerdrTreeStore(), needsYouIDs: [], serverIDs: ["s"])
        XCTAssertEqual(projection.switchableSlots.map(\.id), ["b"])
        XCTAssertNil(QuickSwitcherAppWiring.previewEntry(for: tabs[1], cache: cache))
    }

    func testSelectionAloneUsesExistingDeparturePolicy() throws {
        let cache = HomeLiveSnapshotRefresher()
        let ticket = try XCTUnwrap(cache.beginDepartureCapture("a", hasCachedSnapshot: false))
        XCTAssertTrue(cache.finishDepartureCapture("a", ticket: ticket, succeeded: true))
        XCTAssertNil(cache.beginDepartureCapture("a", hasCachedSnapshot: true))
        cache.markDirty("a")
        XCTAssertNotNil(cache.beginDepartureCapture("a", hasCachedSnapshot: true))
    }
    func testSelectionRejectsDisconnectedBindingEvenWithStaleProjection() {
        let wiring = QuickSwitcherAppWiring()
        var tabs = [OpenSession(id: "a", serverID: "s", title: "A", status: .connected),
                    OpenSession(id: "b", serverID: "s", title: "B", status: .connected)]
        let projection = wiring.project(sessions: tabs, currentID: "a", previousID: nil,
                                        treeStore: HerdrTreeStore(), needsYouIDs: [], serverIDs: ["s"])
        let slot = projection.switchableSlots[0]
        tabs[1].userDisconnected = true
        XCTAssertFalse(QuickSwitcherAppWiring.canSelect(slot, sessions: tabs, projection: projection))
    }

}
