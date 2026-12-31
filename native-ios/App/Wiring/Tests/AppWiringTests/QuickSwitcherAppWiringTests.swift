import AppCore
import AppWiring
import Sessions
import ShinModels
import XCTest

@MainActor
final class QuickSwitcherAppWiringTests: XCTestCase {
    private let root = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core")
    private let branch = RemoteSessionTarget(manager: .hc, name: "t2", hcCoreId: "core", hcParent: "t1")
    private let leaf = RemoteSessionTarget(manager: .hc, name: "t3", hcCoreId: "core", hcParent: "t2")

    private func fixture() -> (HerdrTreeStore, [OpenSession]) {
        let store = HerdrTreeStore()
        let rows = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1","name":"Root"},{"address":"t2","name":"Branch","parent":"t1"},{"address":"t3","name":"Leaf","parent":"t2","status":"blocked"}]}"#)
        store.record(rows: rows, for: root, serverID: "saved", source: .discoveryRead,
                     startedEpoch: store.beginEpoch(), entries: [root, branch, leaf].map {
            HcListEntry(target: $0, status: nil, template: nil)
        })
        return (store, [
            OpenSession(id: "other", serverID: "other", title: "Other", target: branch),
            OpenSession(id: "root", serverID: "saved", title: "Root", target: root),
            OpenSession(id: "branch", serverID: "saved", title: "Branch", target: branch),
            OpenSession(id: "leaf", serverID: "saved", title: "Leaf", target: leaf)
        ])
    }

    func testCleanSwitchSkipsRedundantDepartureReadback() throws {
        let refresher = HomeLiveSnapshotRefresher()
        let first = try XCTUnwrap(refresher.beginDepartureCapture("tab", hasCachedSnapshot: false))
        refresher.finishDepartureCapture("tab", ticket: first, succeeded: true)
        var captures = 0
        if refresher.beginDepartureCapture("tab", hasCachedSnapshot: true) != nil { captures += 1 }
        XCTAssertEqual(captures, 0)
        refresher.markDirty("tab")
        if let ticket = refresher.beginDepartureCapture("tab", hasCachedSnapshot: true) {
            captures += 1
            refresher.finishDepartureCapture("tab", ticket: ticket, succeeded: true)
        }
        XCTAssertNil(refresher.beginDepartureCapture("tab", hasCachedSnapshot: true))
        XCTAssertEqual(captures, 1)
    }

    func testDepartureCaptureFailureAndOverlappingOutput() throws {
        let refresher = HomeLiveSnapshotRefresher()
        let first = try XCTUnwrap(refresher.beginDepartureCapture("tab", hasCachedSnapshot: false))
        XCTAssertNil(refresher.beginDepartureCapture("tab", hasCachedSnapshot: false))
        refresher.markDirty("tab")
        let second = try XCTUnwrap(refresher.beginDepartureCapture("tab", hasCachedSnapshot: false))
        XCTAssertTrue(refresher.finishDepartureCapture("tab", ticket: second, succeeded: true))
        XCTAssertFalse(refresher.finishDepartureCapture("tab", ticket: first, succeeded: false))
        XCTAssertFalse(refresher.isDirty("tab"))
        refresher.markDirty("tab")
        let failed = try XCTUnwrap(refresher.beginDepartureCapture("tab", hasCachedSnapshot: true))
        XCTAssertTrue(refresher.finishDepartureCapture("tab", ticket: failed, succeeded: false))
        XCTAssertTrue(refresher.isDirty("tab"))
        XCTAssertNotNil(refresher.beginDepartureCapture("tab", hasCachedSnapshot: true))
    }

    func testRailPreviewReadsEntryCapturedAtNotShownAt() {
        let cache = HomeSnapshotHotCache()
        let session = OpenSession(id: "tab", serverID: "saved", title: "Shell")
        let key = HomeSnapshotWiring.key(for: session)
        let captured = Date(timeIntervalSince1970: 100)
        cache.store(Data([1]), capturedAt: captured, key: key, sessionID: session.id)
        cache.touch(key: key, shownAt: captured.addingTimeInterval(30))
        XCTAssertEqual(QuickSwitcherAppWiring.previewEntry(for: session, cache: cache)?.capturedAt, captured)
        XCTAssertNotEqual(QuickSwitcherAppWiring.previewEntry(for: session, cache: cache)?.capturedAt, cache.times[key])
        cache.store(Data([2]), capturedAt: captured.addingTimeInterval(-1), key: key, sessionID: session.id)
        XCTAssertEqual(QuickSwitcherAppWiring.previewEntry(for: session, cache: cache)?.data, Data([1]))
    }

    func testSwitcherSessionsCarryStableServerIDAndNestedParent() {
        let (store, tabs) = fixture()
        let wiring = QuickSwitcherAppWiring()
        let row = wiring.switcherSession(for: tabs[3], hostTitle: "Computer", sessions: tabs, treeStore: store)
        XCTAssertEqual(row.serverID, "saved")
        XCTAssertEqual(row.parentSessionID, "branch")
        XCTAssertEqual(row.ancestry, ["Root", "Branch"])
        XCTAssertNil(wiring.switcherSession(for: tabs[2], hostTitle: "Computer", sessions: tabs, treeStore: store).parentSessionID)
    }

    func testIntermediateCoordinatorExposesBothLineageAndOwnHelpersBadge() {
        let (store, tabs) = fixture()
        let lineage = QuickSwitcherAppWiring.lineage(for: tabs[2], hostTitle: "Computer", treeStore: store)
        XCTAssertEqual(lineage?.parentTitle, "Root")
        XCTAssertEqual(lineage?.hostTitle, "Computer")
        XCTAssertEqual(QuickSwitcherAppWiring.ownHelpers(for: tabs[2], treeStore: store)?.count, 1)
        XCTAssertEqual(QuickSwitcherAppWiring.ownHelpers(for: tabs[2], treeStore: store)?.blocked, 1)
    }

    func testPinnedHelperPromotesToPrimaryWhileKeepingParentAncestry() {
        let (store, tabs) = fixture()
        let wiring = QuickSwitcherAppWiring()
        XCTAssertFalse(wiring.project(sessions: tabs, currentID: "leaf", previousID: nil, treeStore: store, needsYouIDs: []).primarySlots.contains { $0.id == "leaf" })
        wiring.togglePin(for: tabs[3], treeStore: store)
        XCTAssertEqual(wiring.project(sessions: tabs, currentID: "leaf", previousID: nil, treeStore: store, needsYouIDs: []).primarySlots.first?.id, "leaf")
        let row = wiring.switcherSession(for: tabs[3], hostTitle: "Computer", sessions: tabs, treeStore: store)
        XCTAssertNil(row.parentSessionID)
        XCTAssertEqual(row.ancestry, ["Root", "Branch"])
        wiring.togglePin(for: tabs[3], treeStore: store)
        XCTAssertFalse(wiring.project(sessions: tabs, currentID: "leaf", previousID: nil, treeStore: store, needsYouIDs: []).primarySlots.contains { $0.id == "leaf" })
    }

    func testPinDecorationCannotRefreshStaleProof() {
        let (store, initial) = fixture()
        var tabs = initial
        for index in tabs.indices { tabs[index].target?.hcCreatedMs = 1 }
        let rows = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1"},{"address":"t2","parent":"t1"},{"address":"t3","parent":"t2"}]}"#)
        store.record(rows: rows, for: root, serverID: "saved", source: .discoveryRead,
                     startedEpoch: store.beginEpoch(), entries: tabs.dropFirst().compactMap { $0.target }.map {
                         HcListEntry(target: $0, status: nil, template: nil)
                     })
        let wiring = QuickSwitcherAppWiring()
        wiring.togglePin(for: tabs[3], treeStore: store)
        let verified = wiring.project(sessions: tabs, currentID: "other", previousID: nil, treeStore: store,
                                      needsYouIDs: [], serverIDs: ["saved", "other"])
        XCTAssertEqual(verified.switchableSlots.map(\.id), ["leaf", "root", "branch"])
        store.markStale(for: root, serverID: "saved", startedEpoch: store.beginEpoch())
        let result = wiring.project(sessions: tabs, currentID: "other", previousID: nil, treeStore: store,
                                    needsYouIDs: [], serverIDs: ["saved", "other"])
        XCTAssertTrue(result.switchableSlots.isEmpty)
    }

    func testFilteringRetainsPromotionPinAndOpeningOrder() {
        let (store, initial) = fixture()
        var tabs = initial
        for index in tabs.indices { tabs[index].status = .connected }
        let wiring = QuickSwitcherAppWiring()
        wiring.togglePin(for: tabs[3], treeStore: store)
        let before = wiring.project(sessions: tabs, currentID: "root", previousID: nil, treeStore: store,
                                    needsYouIDs: [], serverIDs: ["saved", "other"])
        tabs[3].userDisconnected = true
        _ = wiring.project(sessions: tabs, currentID: "root", previousID: nil, treeStore: store,
                           needsYouIDs: [], serverIDs: ["saved", "other"])
        tabs[3].userDisconnected = false
        let after = wiring.project(sessions: tabs.reversed(), currentID: "root", previousID: nil, treeStore: store,
                                   needsYouIDs: [], serverIDs: ["saved", "other"])
        XCTAssertEqual(before.switchableSlots.map(\.id), after.switchableSlots.map(\.id))
        XCTAssertEqual(after.switchableSlots.first?.id, "leaf")
    }

    func testStaleSlotCannotSelectReboundTab() throws {
        let (store, initial) = fixture()
        var tabs = initial
        for index in tabs.indices { tabs[index].status = .connected }
        let wiring = QuickSwitcherAppWiring()
        let before = wiring.project(sessions: tabs, currentID: "root", previousID: nil, treeStore: store,
                                    needsYouIDs: [], serverIDs: ["saved", "other"])
        let slot = try XCTUnwrap(before.switchableSlots.first { $0.id == "branch" })
        tabs[2].target = .init(manager: .tmux, name: "replacement")
        XCTAssertFalse(QuickSwitcherAppWiring.canSelect(slot, sessions: tabs, projection: before))
    }

    func testOfflineAndUrgentScopesDoNotCrossHosts() {
        let (store, initial) = fixture()
        var tabs = initial
        tabs[1].status = .connected
        tabs[2].status = .connected
        tabs[3].status = .connected
        let wiring = QuickSwitcherAppWiring()
        let result = wiring.project(sessions: tabs, currentID: "leaf", previousID: nil, treeStore: store,
                                    needsYouIDs: ["leaf", "other", "nonexistent"], serverIDs: ["saved", "other"])
        XCTAssertFalse(result.switchableSlots.contains { $0.id == "other" })
        XCTAssertEqual(result.urgentOffRailCount, 0)
    }

}
