import Foundation
import ShinModels
import XCTest
@testable import Inventory

/// Phase 2 (#835) criterion: `HomePinIndex` matches by exact `(serverID, identity)`, so two computers with identical
/// raw identities get two rows, a tmux session with three windows is one session pin, and two Rex blocks in one
/// session are two pins.
final class HomePinIndexTests: XCTestCase {
    private func server(_ id: String, _ name: String) -> ServerProfile {
        ServerProfile(id: id, name: name, host: "\(id).example", port: 22, username: "me")
    }

    private func tmuxTarget(name: String, pid: Int, sessionId: String, created: Int) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .tmux, name: name, sessionId: sessionId, serverPid: pid, sessionCreated: created)
    }

    private func rexTarget(name: String) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .rex, name: name,
            rexInstanceId: "11111111-1111-1111-1111-111111111111",
            rexSessionId: "session:22222222-2222-2222-2222-222222222222",
            rexSocket: "/tmp/rex.sock")
    }

    private func machine(_ id: String, _ name: String, groups: [TreeGroup]) -> TreeMachine {
        TreeMachine(server: server(id, name), connected: true, stateLabel: "Connected", groups: groups)
    }

    func testSameIdentityOnTwoServers() {
        let a = tmuxTarget(name: "team", pid: 100, sessionId: "$1", created: 1_700_000_000)
        let b = tmuxTarget(name: "team", pid: 100, sessionId: "$1", created: 1_700_000_000)
        XCTAssertEqual(a.identity, b.identity, "the raw identities really are identical")
        let tree = ConversationTree(machines: [
            machine("s1", "Mac mini", groups: [TreeGroup(
                id: "tmux:team", label: "team", kind: .tmuxSession,
                conversations: [TreeConversation(id: "\(a.identity):w0", title: "team", target: a)])]),
            machine("s2", "Studio", groups: [TreeGroup(
                id: "tmux:team", label: "team", kind: .tmuxSession,
                conversations: [TreeConversation(id: "\(b.identity):w0", title: "team", target: b)])]),
        ])
        let records = [
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: a.identity), source: .local, rank: 0, shortTitle: "team"),
            HomePinRecord(key: HomeTargetKey(serverID: "s2", identity: b.identity), source: .local, rank: 1, shortTitle: "team"),
        ]
        let items = HomePinIndex.build(tree: tree, records: records)
        XCTAssertEqual(items.count, 2, "two computers with one raw identity are two pins")
        XCTAssertEqual(Set(items.map(\.serverId)), ["s1", "s2"])
        XCTAssertEqual(Set(items.map(\.key)), Set(records.map(\.key)))
    }

    func testThreeWindowsOnePin() {
        let target = tmuxTarget(name: "team", pid: 100, sessionId: "$1", created: 1_700_000_000)
        let windows = (0..<3).map { index in
            TreeConversation(
                id: "\(target.identity):w\(index)", title: "window \(index + 1)", target: target, isOpen: index == 1)
        }
        let tree = ConversationTree(machines: [machine("s1", "Mac mini", groups: [TreeGroup(
            id: "tmux:team", label: "team", kind: .tmuxSession, conversations: windows)])])
        let records = [HomePinRecord(
            key: HomeTargetKey(serverID: "s1", identity: target.identity),
            source: .local, rank: 0, shortTitle: "team")]
        let items = HomePinIndex.build(tree: tree, records: records)
        XCTAssertEqual(items.count, 1, "three windows in one tmux session are one session pin")
        XCTAssertTrue(items[0].isWindowRow, "a tmux row's menu offers \"Pin session to Home\"")
    }

    func testTwoRexBlocksOneSession() {
        let blockA = rexTarget(name: "block:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa")
        let blockB = rexTarget(name: "block:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb")
        let tree = ConversationTree(machines: [machine("s1", "Studio", groups: [TreeGroup(
            id: "rex:session:22222222", label: "session", kind: .other,
            conversations: [
                TreeConversation(id: blockA.identity, title: "Block A", target: blockA),
                TreeConversation(id: blockB.identity, title: "Block B", target: blockB),
            ])])])
        let records = [
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: blockA.identity), source: .local, rank: 0, shortTitle: "Block A"),
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: blockB.identity), source: .local, rank: 1, shortTitle: "Block B"),
        ]
        let items = HomePinIndex.build(tree: tree, records: records)
        XCTAssertEqual(items.count, 2, "two Rex blocks in one session are two pins")
        XCTAssertEqual(Set(items.map(\.title)), ["Block A", "Block B"])
    }

    /// `hc` membership is host-authoritative: once the host has been read, a stale `.hostHC` record cannot keep a
    /// host-unpinned session pinned, and a finished target is never listed (in the `.pinned` group or outside it).
    func testUnpinnedHostHcRecordDoesNotStayPinnedAndFinishedIsExcluded() {
        func hc(_ name: String, created: Int, state: String = "live") -> RemoteSessionTarget {
            RemoteSessionTarget(
                manager: .hc, name: name, hcCoreId: "core1", hcCreatedMs: created,
                hcSocket: "/tmp/hc.sock", hcSession: "default", hcState: state)
        }
        let live = hc("t1a", created: 100)
        let finishedPinned = hc("t2b", created: 200, state: "finished")
        let finishedSpace = hc("t3c", created: 300, state: "finished")
        XCTAssertTrue(live.hasHcIdentity)
        let tree = ConversationTree(machines: [machine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                TreeConversation(id: finishedPinned.identity, title: "Finished pinned", target: finishedPinned),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "hc:sp", label: "herdr", kind: .hcSpace, conversations: [
                TreeConversation(id: live.identity, title: "Live agent", target: live),
                TreeConversation(id: finishedSpace.identity, title: "Finished space", target: finishedSpace),
            ]),
        ])])
        let records = [
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: live.identity), source: .hostHC, rank: 0, shortTitle: "Live agent"),
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: finishedSpace.identity), source: .hostHC, rank: 1, shortTitle: "Finished space"),
        ]
        // The host lists only the finished targets as pinned; the live target is explicitly not pinned.
        let items = HomePinIndex.build(
            tree: tree, records: records,
            hostLabels: ["s1": [finishedPinned.identity, finishedSpace.identity]])
        XCTAssertTrue(
            items.isEmpty,
            "a stale hostHC record does not keep an unpinned host session, and finished targets are excluded")
    }

    /// Plain SSH and Zellij / Screen / Byobu are not eligible, so a name alone never becomes a persistent pin.
    func testIneligibleBackendsAreNeverPinned() {
        let shell = TreeConversation(id: "shell-1", title: "zsh", target: nil)
        let legacy = TreeConversation(
            id: "legacy-1", title: "zellij", target: RemoteSessionTarget(manager: .zellij, name: "zellij"))
        let tree = ConversationTree(machines: [machine("s1", "Studio", groups: [
            TreeGroup(id: "shells", label: "Shells", kind: .shells, conversations: [shell]),
            TreeGroup(id: "zellij:zellij", label: "zellij", kind: .other, conversations: [legacy]),
        ])])
        let records = [
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: shell.id), source: .local, rank: 0, shortTitle: "zsh"),
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: "zellij:zellij"), source: .local, rank: 1, shortTitle: "zellij"),
        ]
        XCTAssertTrue(HomePinIndex.build(tree: tree, records: records).isEmpty)
    }
}
