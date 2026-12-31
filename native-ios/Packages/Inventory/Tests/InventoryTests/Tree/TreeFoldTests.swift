import Foundation
import XCTest
@testable import Inventory
import ShinModels

final class TreeFoldTests: XCTestCase {
    private func hc(_ name: String, spaceId: String = "sp1", pinned: Bool = false, parent: String? = nil, activity: String? = "done", observedAt: Date? = nil) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: name, activity: activity, observedAt: observedAt,
            hcCoreId: "core1", hcCreatedMs: 100, hcSpace: "Shinphony", hcSpaceId: spaceId,
            hcPinned: pinned, hcParent: parent, displayName: name)
    }

    private func tree(_ inputs: [MachineTreeInput]) -> ConversationTree {
        ConversationTree.build(inputs)
    }

    private func input(_ id: String, discovered: [RemoteSessionTarget], open: [OpenConversation] = []) -> MachineTreeInput {
        MachineTreeInput(server: ServerProfile(id: id, name: id, host: "192.0.2.10", port: 22, username: "dev"), connected: true, open: open, discovered: discovered)
    }

    func testTreeFoldCollapsedGroupStaysCollapsed() {
        var fold = TreeFoldState()
        fold.setGroupCollapsed("hc:sp1", collapsed: true)
        XCTAssertEqual(fold.isGroupCollapsed("hc:sp1"), true)
        fold.setGroupCollapsed("hc:sp1", collapsed: false)
        XCTAssertEqual(fold.isGroupCollapsed("hc:sp1"), false)
    }

    func testTreeFoldHelpersStartCollapsedAndExpand() {
        var fold = TreeFoldState()
        XCTAssertEqual(fold.helpersExpanded("parent-1"), false)
        fold.setHelpersExpanded("parent-1", expanded: true)
        XCTAssertEqual(fold.helpersExpanded("parent-1"), true)
        fold.setHelpersExpanded("parent-1", expanded: false)
        XCTAssertEqual(fold.helpersExpanded("parent-1"), false)
        fold.expandHelperParents(["parent-2"])
        XCTAssertEqual(fold.helpersExpanded("parent-2"), true)
    }

    func testTreeFoldRevealExpandsMachineGroupAndParent() {
        let t = tree([input("m1", discovered: [
            hc("t1jv"), hc("t1mk", parent: "t1jv"),
        ])])
        let loc = t.location(of: hc("t1mk").identity)!
        var fold = TreeFoldState(collapsedGroupIds: ["machine:m1", loc.group.id], expandedMachineIds: [])
        fold.reveal(loc)
        XCTAssertEqual(fold.isGroupCollapsed("machine:m1"), false)
        XCTAssertEqual(fold.isGroupCollapsed(loc.group.id), false)
        XCTAssertEqual(fold.expandedMachineIds, ["m1"])
        XCTAssertEqual(fold.helpersExpanded(loc.parent!.id), true)
    }

    func testTreeFoldMachineExpandedToggle() {
        var fold = TreeFoldState()
        fold.setMachineExpanded("m1", expanded: true)
        XCTAssertEqual(fold.expandedMachineIds, ["m1"])
        fold.setMachineExpanded("m1", expanded: false)
        XCTAssertEqual(fold.expandedMachineIds, [])
    }

    func testTreeSingleComputerSkipsComputerLevel() {
        let one = tree([input("only", discovered: [hc("t1jv")])])
        XCTAssertEqual(treeShowsComputerLevel(one), false)
        XCTAssertEqual(flattenedTreeGroups(one).map(\.id), one.machines[0].groups.map(\.id))
        let two = tree([
            input("a", discovered: [hc("t1jv")]),
            input("b", discovered: [hc("t2ab", spaceId: "sp2")]),
        ])
        XCTAssertEqual(treeShowsComputerLevel(two), true)
    }

    func testTreeOtherTerminalsCollectShells() {
        let now = Date(timeIntervalSince1970: 1763300000)
        let t = tree([input("m1", discovered: [hc("t1jv")], open: [
            OpenConversation(id: "tab-1", title: "Shell", activity: "idle", updatedAt: now),
            OpenConversation(id: "tab-2", title: "Shell 2", activity: "idle", updatedAt: now),
        ])])
        let others = otherTerminalConversations(t.machines[0])
        XCTAssertEqual(others.map(\.title), ["Shell", "Shell 2"])
        XCTAssertEqual(otherTerminalsLabel(others.count), "Other terminals (2)")
    }

    func testTreeOlderCollectsRowsIdleOverADay() {
        let now = Date(timeIntervalSince1970: 1763300000)
        let t = tree([input("m1", discovered: [
            hc("told", observedAt: now.addingTimeInterval(-25 * 3600)),
            hc("trecent", observedAt: now.addingTimeInterval(-3600)),
            hc("tay", observedAt: now.addingTimeInterval(-86400)),
        ])])
        let older = olderConversations(t.machines[0], now: now)
        XCTAssertEqual(older.map { $0.target?.name }, ["told"])
        XCTAssertEqual(olderLabel(older.count), "Older (1)")
    }

    func testTreePinnedListedAgainKeyScope() {
        let pinned = hc("t20f", pinned: true)
        XCTAssertEqual(listedAgainInTree(.pinned, pinned), false)
        XCTAssertEqual(listedAgainInTree(.hcSpace, pinned), false)
        XCTAssertEqual(listedAgainInTree(.hcSpace, hc("t1jv")), false)
        XCTAssertEqual(treeKeyScope(kind: .tmuxSession, groupId: "tmux:work", target: pinned), "")
    }
}
