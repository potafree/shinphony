import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// TF239 (#832) criterion 1/2: the `Pinned` section is authoritative and lists **every** live Pinned session across
/// all connected computers, both opened (also promoted into `Continue Working` with its pin badge) and un-opened.
/// Only the cards actually rendered in `Continue Working` claim a slot, so a session hidden behind `Show all` is
/// neither lost from `Pinned` nor wrongly swallowed from `Working`.
final class HomePinnedCompleteTests: XCTestCase {
    private let now = HomeTestSupport.now

    /// Eight Pinned sessions across two machines, sorted newest-first by `updatedAt`.
    private func eightPinnedTree() -> ConversationTree {
        func pinned(_ id: String, _ index: Int, isOpen: Bool = true) -> TreeConversation {
            HomeTestSupport.treeConversation(
                id, title: "Pinned \(index)", activity: "idle", isOpen: isOpen,
                updatedAt: now.addingTimeInterval(Double(-10 * index)))
        }
        let s1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                pinned("p1", 1), pinned("p2", 2), pinned("p3", 3), pinned("p4", 4),
            ], pinned: true, subtitle: "herdr"),
        ])
        let s2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                pinned("p5", 5), pinned("p6", 6), pinned("p7", 7), pinned("p8", 8, isOpen: false),
            ], pinned: true, subtitle: "herdr"),
        ])
        return ConversationTree(machines: [s1, s2])
    }

    /// p1…p7 are open (7 recents), p8 is un-opened; the phone card limit is 4, so p1–p4 are visible and p5–p7 hide
    /// behind `Show all`.
    private func eightPinnedInput() -> HomeListInput {
        let recents = (1...7).map { index in
            RecentCandidate(id: "p\(index)", serverId: index <= 4 ? "s1" : "s2",
                            focusedAt: now.addingTimeInterval(Double(-30 * index)), connected: true)
        }
        var input = HomeTestSupport.input(
            tree: eightPinnedTree(), recent: recents, expandedMachines: ["s1", "s2"])
        input.layout = .cards
        return input
    }

    func testPinnedListsEveryLivePinnedSessionEvenWhenHiddenBehindShowAll() {
        let snap = HomeListSnapshot.build(eightPinnedInput())

        let recent = snap.sections.first { $0.id == "recent" }?.items.filter { $0.kind == .sessionCard } ?? []
        XCTAssertEqual(recent.count, 4, "the phone shows four cards before Show all")
        XCTAssertEqual(Set(recent.compactMap { $0.card?.sessionId }), ["p1", "p2", "p3", "p4"])
        XCTAssertTrue(recent.allSatisfy { $0.card?.isPinned == true },
                      "opened Pinned sessions keep their pin badge in Continue Working")
        XCTAssertTrue(snap.allItems.contains { $0.id == "continue-show-all" },
                      "three more open Pinned sessions hide behind Show all")

        let pinned = snap.sections.first { $0.id == "pinned" }?.items ?? []
        XCTAssertEqual(pinned.count, 8, "all eight live Pinned sessions are listed")
        XCTAssertEqual(Set(pinned.compactMap { $0.tree?.id }),
                       ["p1", "p2", "p3", "p4", "p5", "p6", "p7", "p8"],
                       "no Pinned session is filtered out by the Continue Working cap")
        XCTAssertEqual(pinned.map(\.kind), Array(repeating: .treeRow, count: 8))
    }

    func testEveryItemIdAcrossEverySectionIsUnique() {
        let snap = HomeListSnapshot.build(eightPinnedInput())
        XCTAssertEqual(Set(snap.itemIds).count, snap.itemIds.count,
                       "diffable data source ids must stay unique even when a session appears in two sections")
    }

    func testWorkingSessionHiddenBehindShowAllIsStillListedInWorking() {
        let s1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                HomeTestSupport.treeConversation("p1", title: "Pinned 1", activity: "idle", isOpen: true,
                                                 updatedAt: now.addingTimeInterval(-10)),
                HomeTestSupport.treeConversation("p2", title: "Pinned 2", activity: "idle", isOpen: true,
                                                 updatedAt: now.addingTimeInterval(-20)),
                HomeTestSupport.treeConversation("p3", title: "Pinned 3", activity: "idle", isOpen: true,
                                                 updatedAt: now.addingTimeInterval(-30)),
                HomeTestSupport.treeConversation("p4", title: "Pinned 4", activity: "idle", isOpen: true,
                                                 updatedAt: now.addingTimeInterval(-40)),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "sp1", label: "Shinphony", kind: .hcSpace, conversations: [
                HomeTestSupport.treeConversation("w1", title: "Working five", activity: "working",
                                                 updatedAt: now.addingTimeInterval(-50)),
                HomeTestSupport.treeConversation("w2", title: "Working six", activity: "working",
                                                 updatedAt: now.addingTimeInterval(-60)),
            ]),
        ])
        let recents = ["p1", "p2", "p3", "p4", "w1"].enumerated().map { index, id in
            RecentCandidate(id: id, serverId: "s1",
                            focusedAt: now.addingTimeInterval(Double(-30 * (index + 1))), connected: true)
        }
        var input = HomeTestSupport.input(
            tree: ConversationTree(machines: [s1]), recent: recents, expandedMachines: ["s1"])
        input.layout = .cards

        let snap = HomeListSnapshot.build(input)
        let recentCards = snap.sections.first { $0.id == "recent" }?.items.filter { $0.kind == .sessionCard } ?? []
        XCTAssertEqual(Set(recentCards.compactMap { $0.card?.sessionId }), ["p1", "p2", "p3", "p4"],
                       "the unpinned working session ranks fifth and hides behind Show all")
        let working = snap.sections.first { $0.id == "working" }?.items.compactMap { $0.tree?.id } ?? []
        XCTAssertTrue(working.contains("w1"),
                      "a Working session hidden behind Show all is not swallowed by the visibility cap")
        XCTAssertTrue(Set(working).isSuperset(of: ["w1", "w2"]))
        XCTAssertEqual(Set(snap.itemIds).count, snap.itemIds.count)
    }
}
