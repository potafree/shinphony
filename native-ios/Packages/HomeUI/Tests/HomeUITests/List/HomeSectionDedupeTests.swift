import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// TF 235 (W1-3, #810) criterion 2 with the TF239 (#832) contract: `Continue Working` is restored as real snapshot
/// cards and an opened Pinned session is promoted into it with its pin badge, while `Pinned` is authoritative and
/// lists **every** live Pinned session (opened or not). The sections stay distinct by `HomeListItem.id`, not by raw
/// session id: the same session may appear as a `card:` in Continue Working and a `pinned:` row below. `Working`
/// never draws a "No preview yet" placeholder card and never repeats a session shown in `Needs You`, the visible
/// `Continue Working` cards or `Pinned`.
final class HomeSectionDedupeTests: XCTestCase {
    private let now = HomeTestSupport.now

    private func tree() -> ConversationTree {
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                TreeConversation(id: "pin-open", title: "Pinned open", activity: "idle",
                                 updatedAt: now.addingTimeInterval(-30), isOpen: true),
                TreeConversation(id: "pin-1", title: "Pinned one", activity: "idle",
                                 updatedAt: now.addingTimeInterval(-300)),
                TreeConversation(id: "pin-2", title: "Pinned two", activity: "idle",
                                 updatedAt: now.addingTimeInterval(-400)),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "hc:sp1", label: "Shinphony", kind: .hcSpace, conversations: [
                TreeConversation(id: "idle-open", title: "Idle open", activity: "idle",
                                 updatedAt: now.addingTimeInterval(-60), isOpen: true),
                TreeConversation(id: "wk-1", title: "Remote working one", activity: "working",
                                 updatedAt: now.addingTimeInterval(-120)),
                TreeConversation(id: "wk-2", title: "Remote working two", activity: "working",
                                 updatedAt: now.addingTimeInterval(-180)),
            ]),
            TreeGroup(id: "shells", label: "Shells", kind: .shells, conversations: [
                TreeConversation(id: "tab:shell-open", title: "zsh", agent: nil, activity: nil,
                                 updatedAt: now.addingTimeInterval(-90), isOpen: true),
            ]),
        ])
        return ConversationTree(machines: [machine])
    }

    private func input() -> HomeListInput {
        var input = HomeTestSupport.input(
            entries: [HomeTestSupport.entry(
                "ny-1", title: "Approve deploy?", state: .question, message: "Deploy?",
                hostId: "s1", hostName: "Mac mini")],
            tree: tree(),
            recent: [
                RecentCandidate(id: "pin-open", serverId: "s1", focusedAt: now.addingTimeInterval(-30), connected: true),
                RecentCandidate(id: "idle-open", serverId: "s1", focusedAt: now.addingTimeInterval(-60), connected: true),
                RecentCandidate(id: "tab:shell-open", serverId: "s1", focusedAt: now.addingTimeInterval(-90), connected: true),
            ],
            expandedMachines: ["s1"])
        input.layout = .cards
        return input
    }

    private func ids(_ snapshot: HomeListSnapshot, section: String) -> Set<String> {
        let items = snapshot.sections.first { $0.id == section }?.items ?? []
        return Set(items.compactMap { $0.card?.sessionId ?? $0.tree?.id })
    }

    func testContinueWorkingRestoresRecentAndConnectedCardsWithZeroOverlapAcrossPinnedAndWorking() {
        let snap = HomeListSnapshot.build(input())

        XCTAssertEqual(
            snap.sections.map(\.id),
            ["needs-you", "recent", "pinned", "working", "computers:s1"],
            "top sections keep the plan's order and are strictly exclusive")

        let recent = snap.sections.first { $0.id == "recent" }
        XCTAssertEqual(recent?.title, "Continue Working")
        let recentCards = recent?.items.filter { $0.kind == .sessionCard } ?? []
        XCTAssertEqual(recentCards.count, 3, "opened/connected sessions become real snapshot cards")
        XCTAssertEqual(Set(recentCards.compactMap { $0.card?.sessionId }),
                       ["pin-open", "idle-open", "tab:shell-open"])

        let openedPinned = recentCards.first { $0.card?.sessionId == "pin-open" }
        XCTAssertEqual(openedPinned?.card?.isPinned, true, "the promoted Pinned session keeps its pin badge")

        let pinned = snap.sections.first { $0.id == "pinned" }?.items ?? []
        XCTAssertEqual(pinned.map(\.kind), [.treeRow, .treeRow, .treeRow])
        XCTAssertEqual(Set(pinned.compactMap { $0.tree?.id }), ["pin-open", "pin-1", "pin-2"],
                       "Pinned is authoritative: it lists the opened Pinned session too, not only the compact rows")

        let working = snap.sections.first { $0.id == "working" }?.items ?? []
        XCTAssertEqual(working.map(\.kind), [.treeRow, .treeRow])
        XCTAssertEqual(Set(working.compactMap { $0.tree?.id }), ["wk-1", "wk-2"])
        XCTAssertFalse(working.contains { $0.kind == .sessionCard || $0.kind == .needsYouCard },
                       "Working never draws a placeholder snapshot card")

        // A session may appear in both `Continue Working` (as a card) and `Pinned` (as a row); the diffable
        // data source stays correct because every `HomeListItem.id` is unique across the whole snapshot.
        XCTAssertEqual(Set(snap.itemIds).count, snap.itemIds.count, "duplicate diffable item id")
        XCTAssertTrue(ids(snap, section: "working").isDisjoint(with: ids(snap, section: "needs-you")))
        XCTAssertTrue(ids(snap, section: "working").isDisjoint(with: ids(snap, section: "pinned")))
    }

    /// #810 round 2: an un-opened Pinned session is a compact row on the iPad Dashboard too, never a big empty
    /// "No preview yet" card (which the plan forbids for Pinned/Working).
    func testDashboardPinnedSectionUsesCompactRowsNotPlaceholderCards() {
        var dashboard = input()
        dashboard.presentation = .dashboard
        dashboard.cardMetrics = .dashboard(width: 1366)
        let snap = HomeListSnapshot.build(dashboard)
        let pinned = snap.sections.first { $0.id == "pinned" }
        XCTAssertNotNil(pinned, "every Pinned session is still listed on the dashboard")
        XCTAssertEqual(pinned?.style, .list)
        XCTAssertEqual(pinned?.items.map(\.kind), [.treeRow, .treeRow, .treeRow])
        XCTAssertEqual(Set(pinned?.items.compactMap { $0.tree?.id } ?? []), ["pin-open", "pin-1", "pin-2"])
        XCTAssertFalse(pinned?.items.contains { $0.kind == .sessionCard } ?? true,
                       "no empty placeholder cards for un-opened Pinned sessions")
    }
}
