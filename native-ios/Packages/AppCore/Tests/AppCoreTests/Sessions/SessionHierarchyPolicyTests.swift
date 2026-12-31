import AppCore
import Sessions
import ShinModels
import XCTest

final class SessionHierarchyPolicyTests: XCTestCase {
    private let store = HerdrTreeStore()
    private let root = RemoteSessionTarget(manager: .hc, name: "t1", hcCoreId: "core1")
    private let branch = RemoteSessionTarget(manager: .hc, name: "peer/t2", hcCoreId: "core1", hcParent: "t1")
    private let leaf = RemoteSessionTarget(manager: .hc, name: "peer/t3", hcCoreId: "core1", hcParent: "peer/t2")
    private let tree = #"{"terminals":[{"address":"t1"},{"address":"peer/t2","parent":"t1"},{"address":"peer/t3","parent":"peer/t2","status":"blocked"}]}"#

    private func record(_ raw: String) {
        store.record(rows: HcProvider.parseListJSON(raw), for: root, serverID: "s1", source: .discoveryRead,
                     startedEpoch: store.beginEpoch())
    }
    private func tab(_ id: String, _ target: RemoteSessionTarget? = nil) -> OpenSession {
        OpenSession(id: id, serverID: "s1", title: id, target: target)
    }
    private func project(_ tabs: [OpenSession], _ latch: inout SessionWorkingSetLatch,
                         current: String? = nil, previous: String? = nil, urgent: Set<String> = []) -> QuickSwitcherRailProjection {
        QuickSwitcherRailProjection.build(openSessions: tabs, currentID: current, previousID: previous,
                                         treeStore: store, latch: &latch, needsYouIDs: urgent)
    }

    func testRootsAndNonHcAlwaysPrimary() {
        record(tree)
        var latch = SessionWorkingSetLatch()
        let result = project([tab("root", root), tab("ssh"), tab("tmux", .init(manager: .tmux, name: "work"))], &latch)
        XCTAssertEqual(result.primarySlots.map(\.sessionID), ["root", "ssh", "tmux"])
    }

    func testIntermediateStaysPrimaryUntilTabCloseThenReclassifies() {
        record(tree)
        var latch = SessionWorkingSetLatch()
        let tabs = [tab("root", root), tab("branch", branch), tab("leaf", leaf)]
        XCTAssertEqual(project(tabs, &latch).primarySlots.map(\.sessionID), ["root", "branch"])
        record(#"{"terminals":[{"address":"t1"},{"address":"peer/t2","parent":"t1"},{"address":"peer/t3","parent":"peer/t2","state":"finished"}]}"#)
        XCTAssertEqual(project(tabs, &latch).primarySlots.map(\.sessionID), ["root", "branch"])
        _ = project([tabs[0]], &latch)
        XCTAssertEqual(project(tabs, &latch).primarySlots.map(\.sessionID), ["root"])
    }

    func testTransientLeafExcludedFromPrimaryRailSlots() {
        record(tree)
        var latch = SessionWorkingSetLatch()
        let result = project([tab("root", root), tab("branch", branch), tab("leaf", leaf)], &latch,
                             current: "leaf", urgent: ["leaf"])
        XCTAssertEqual(result.primarySlots.map(\.sessionID), ["root", "branch"])
        XCTAssertEqual(result.currentLeafContext?.leafSessionID, "leaf")
        XCTAssertEqual(result.currentLeafContext?.parentAddress, "peer/t2")
        XCTAssertEqual(result.currentLeafContext?.parentSessionID, "branch")
        XCTAssertEqual(result.currentLeafContext?.rootAddress, "t1")
        XCTAssertEqual(result.urgentOffRailCount, 0)
        XCTAssertEqual(result.urgentTargets, [])
    }

    func testPinnedHelperPromotesWhileKeepingParentAncestry() {
        record(tree)
        var pinned = leaf
        pinned.hcPinned = true
        var latch = SessionWorkingSetLatch()
        let result = project([tab("root", root), tab("branch", branch), tab("leaf", pinned)], &latch)
        XCTAssertEqual(result.primarySlots.map(\.sessionID), ["leaf", "root", "branch"])
        XCTAssertEqual(store.ancestry(for: leaf, serverID: "s1").map(\.address), ["peer/t2", "t1"])
    }

    func testCycleAndOrphanFallbackToPrimary() {
        record(#"{"terminals":[{"address":"t1","parent":"peer/t2"},{"address":"peer/t2","parent":"t1"},{"address":"peer/t3","parent":"t9"},{"address":"t4","parent":"t4"}]}"#)
        var latch = SessionWorkingSetLatch()
        let selfLoop = RemoteSessionTarget(manager: .hc, name: "t4", hcCoreId: "core1", hcParent: "t4")
        XCTAssertEqual(project([tab("root", root), tab("branch", branch), tab("leaf", leaf), tab("loop", selfLoop)], &latch).primarySlots.map(\.sessionID),
                       ["root", "branch", "leaf", "loop"])
    }

    func testRailSlotsStayFrozenAcrossABACSwitches() {
        record(tree)
        var latch = SessionWorkingSetLatch()
        let tabs = [tab("A", root), tab("B", branch), tab("C"), tab("leaf", leaf)]
        var previous: String?
        for current in ["A", "B", "A", "C", "B"] {
            let incoming = previous == nil ? tabs : tabs.sorted { $0.id == current && $1.id != current }
            let result = project(incoming, &latch, current: current, previous: previous, urgent: ["leaf"])
            XCTAssertEqual(result.primarySlots.map(\.sessionID), ["A", "B", "C"])
            XCTAssertNil(result.currentLeafContext)
            previous = current
        }
    }

    func testDeadChildFilteredBeforeOrphanPromotion() {
        record(#"{"terminals":[]}"#)
        var dead = tab("leaf", leaf)
        dead.failure = .targetGone
        var latch = SessionWorkingSetLatch()
        let result = QuickSwitcherRailProjection.build(openSessions: [dead, tab("root", root)], currentID: "root",
            previousID: nil, treeStore: store, latch: &latch, needsYouIDs: ["leaf"], eligibleIDs: ["root"])
        XCTAssertFalse(result.primarySlots.contains { $0.id == "leaf" })
        XCTAssertEqual(result.urgentOffRailCount, 0)
    }

    func testDeadOrLeafCurrentWithOneOtherPrimary() {
        record(tree)
        var latch = SessionWorkingSetLatch()
        let result = QuickSwitcherRailProjection.build(openSessions: [tab("root", root), tab("leaf", leaf)], currentID: "leaf",
            previousID: nil, treeStore: store, latch: &latch, needsYouIDs: ["leaf"], eligibleIDs: ["root"])
        XCTAssertEqual(result.current?.id, "leaf")
        XCTAssertEqual(result.switchableSlots.map(\.id), ["root"])
        XCTAssertEqual(result.urgentOffRailCount, 0)
    }

    func testLiveOrphanAndCycleRemainReachable() {
        record(#"{"terminals":[{"address":"t1","parent":"peer/t2"},{"address":"peer/t2","parent":"t1"},{"address":"peer/t3","parent":"t9"}]}"#)
        var latch = SessionWorkingSetLatch()
        let result = QuickSwitcherRailProjection.build(openSessions: [tab("r", root), tab("b", branch), tab("l", leaf)],
            currentID: nil, previousID: nil, treeStore: store, latch: &latch, needsYouIDs: [], eligibleIDs: ["r", "b", "l"])
        XCTAssertEqual(result.switchableSlots.map(\.id), ["r", "b", "l"])
    }

}
