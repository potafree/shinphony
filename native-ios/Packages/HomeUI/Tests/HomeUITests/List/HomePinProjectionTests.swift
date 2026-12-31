import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

/// Phase 2 (#835) criterion: the mixed 8-pin projection (4 hc + 2 tmux + 2 Rex) survives focus, attention and
/// expand/collapse and is restored by clearing search; un-opened bookmarks never produce terminal cards.
final class HomePinProjectionTests: XCTestCase {
    private let now = HomeTestSupport.now

    private func tmux(_ name: String, pid: Int, session: String, created: Int) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .tmux, name: name, sessionId: session, serverPid: pid, sessionCreated: created)
    }

    private func rex(_ block: String, instance: String) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .rex, name: block, rexInstanceId: instance,
            rexSessionId: "session:22222222-2222-2222-2222-222222222222", rexSocket: "/tmp/rex.sock")
    }

    private func hcConversation(_ id: String, _ title: String, _ index: Int, isOpen: Bool = true) -> TreeConversation {
        HomeTestSupport.treeConversation(
            id, title: title, activity: "idle", isOpen: isOpen,
            updatedAt: now.addingTimeInterval(Double(-30 * index)))
    }

    /// 4 hc pins (in the tree's `.pinned` groups) plus 2 tmux + 2 Rex pins (stored records), across two computers.
    private func dataset() -> (tree: ConversationTree, records: [HomePinRecord]) {
        let tmuxTargets = [
            tmux("build", pid: 1, session: "$1", created: 100),
            tmux("deploy", pid: 1, session: "$2", created: 200),
        ]
        let tmuxConversations = tmuxTargets.map { target in
            TreeConversation(id: "\(target.identity):w0", title: target.name, target: target)
        }
        let rexTargets = [
            rex("block:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", instance: "11111111-1111-1111-1111-111111111111"),
            rex("block:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", instance: "33333333-3333-3333-3333-333333333333"),
        ]
        let rexConversations = rexTargets.map { target in
            TreeConversation(id: target.identity, title: String(target.name.suffix(4)), target: target)
        }
        let m1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                hcConversation("hc1", "Herdr one", 1), hcConversation("hc2", "Herdr two", 2),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "tmux:build", label: "build", kind: .tmuxSession, conversations: [tmuxConversations[0]]),
            TreeGroup(id: "tmux:deploy", label: "deploy", kind: .tmuxSession, conversations: [tmuxConversations[1]]),
            TreeGroup(id: "rex:s1", label: "session", kind: .other, conversations: [rexConversations[0]]),
        ])
        let m2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                hcConversation("hc3", "Herdr three", 3), hcConversation("hc4", "Herdr four", 4),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "rex:s2", label: "session", kind: .other, conversations: [rexConversations[1]]),
        ])
        let records = [
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: tmuxTargets[0].identity), source: .local, rank: 0, shortTitle: "build"),
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: tmuxTargets[1].identity), source: .local, rank: 1, shortTitle: "deploy"),
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: rexTargets[0].identity), source: .local, rank: 2, shortTitle: "rex A"),
            HomePinRecord(key: HomeTargetKey(serverID: "s2", identity: rexTargets[1].identity), source: .local, rank: 3, shortTitle: "rex B"),
        ]
        return (ConversationTree(machines: [m1, m2]), records)
    }

    private func input(_ tree: ConversationTree, _ records: [HomePinRecord]) -> HomeListInput {
        var input = HomeTestSupport.input(tree: tree, expandedMachines: ["s1", "s2"], layout: .cards)
        input.homePinRecords = records
        return input
    }

    private func pinnedIds(_ input: HomeListInput) -> [String] {
        HomeListSnapshot.build(input).sections.first { $0.id == "pinned" }?.items.map(\.id) ?? []
    }

    func testPinsSurviveAttentionAndSearch() {
        let (tree, records) = dataset()
        let baseline = pinnedIds(input(tree, records))
        XCTAssertEqual(baseline.count, 8, "4 hc + 2 tmux + 2 Rex are all listed")

        var focused = input(tree, records)
        focused.currentId = "hc1"
        XCTAssertEqual(pinnedIds(focused), baseline, "focus does not reorder or drop Pinned")

        var expanded = input(tree, records)
        expanded.continueExpanded = true
        expanded.needsYouExpanded = true
        XCTAssertEqual(pinnedIds(expanded), baseline, "expand/collapse does not change Pinned")

        // A pin that needs attention (blocked) stays in Pinned while it also appears in Needs You.
        let blocked = ConversationTree(machines: tree.machines.map { machine in
            machine.copyWith(groups: machine.groups.map { group in
                group.copyWith(conversations: group.conversations.map { conversation in
                    conversation.id == "hc1" ? conversation.copyWith(activity: "blocked") : conversation
                })
            })
        })
        XCTAssertEqual(pinnedIds(input(blocked, records)), baseline, "a pin in Needs You stays in Pinned")

        // Search filters the current view; clearing it restores all 8 in the same order.
        let searched = filterHomeListInput(input(tree, records), query: "zzzznomatch")
        XCTAssertLessThan(pinnedIds(searched).count, 8, "a non-matching search filters the current view")
        let cleared = filterHomeListInput(input(tree, records), query: "")
        XCTAssertEqual(pinnedIds(cleared), baseline, "clearing search restores all pins in order")
    }

    /// Two computers share one raw id: pinning `s1`'s id must badges only `s1` and must not claim `s2`'s session.
    func testSameRawIdOnTwoServersDoesNotLeakPinBadgeOrClaimAcrossHosts() {
        let s1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                HomeTestSupport.treeConversation("shared", title: "Shared on s1", activity: "idle", isOpen: true),
            ], pinned: true, subtitle: "herdr"),
        ])
        let s2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "hc:sp", label: "herdr", kind: .hcSpace, conversations: [
                HomeTestSupport.treeConversation("shared", title: "Shared on s2", activity: "working", isOpen: true),
            ]),
        ])
        let recents = [
            RecentCandidate(id: "shared", serverId: "s1", focusedAt: now.addingTimeInterval(-10), connected: true),
            RecentCandidate(id: "shared", serverId: "s2", focusedAt: now.addingTimeInterval(-20), connected: true),
        ]
        var input = HomeTestSupport.input(
            tree: ConversationTree(machines: [s1, s2]), recent: recents,
            expandedMachines: ["s1", "s2"], layout: .cards)
        input.homePinRecords = []

        let snapshot = HomeListSnapshot.build(input)
        let cards = snapshot.allItems.filter { $0.kind == .sessionCard }
        let s1Card = try? XCTUnwrap(cards.first { $0.id == "card:s1/shared" })
        let s2Card = try? XCTUnwrap(cards.first { $0.id == "card:s2/shared" })
        XCTAssertNotNil(s1Card)
        XCTAssertNotNil(s2Card, "s1's pin must not claim s2's same raw id")
        XCTAssertEqual(s1Card?.card?.isPinned, true, "s1's card carries the pin badge")
        XCTAssertEqual(s2Card?.card?.isPinned, false, "the pin badge must not leak onto s2's card")
    }

    func testUnopenedPinsNeverMakeCards() {
        let conversations = (1...12).map { index in
            hcConversation("u\(index)", "Unopened \(index)", index, isOpen: false)
        }
        let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: conversations, pinned: true, subtitle: "herdr"),
        ])
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"], layout: .cards)
        input.homePinRecords = []

        let snapshot = HomeListSnapshot.build(input)
        XCTAssertEqual(snapshot.allItems.filter { $0.kind == .sessionCard }.count, 0, "no un-opened bookmark makes a card")
        let pinned = snapshot.sections.first { $0.id == "pinned" }?.items ?? []
        XCTAssertEqual(pinned.count, 12, "all twelve un-opened bookmarks are rows")
        XCTAssertEqual(pinned.map(\.kind), Array(repeating: .treeRow, count: 12))
    }
}
