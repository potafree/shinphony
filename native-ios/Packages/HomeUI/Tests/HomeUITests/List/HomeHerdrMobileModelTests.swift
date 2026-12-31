import Foundation
import Inventory
import ShinModels
import XCTest
@testable import HomeUI

final class HomeHerdrMobileModelTests: XCTestCase {
    private let now = HomeTestSupport.now

    /// (e) HomeListModel herdr-mobile sections: Needs You -> Pinned -> Working -> Computers & Spaces (Shells collapsed) -> History (no dead olderRow).
    func testHerdrMobileSectionOrderDedupedPinnedCollapsedShellsAndNoOlderRow() {
        let needsYouEntry = HomeTestSupport.entry(
            "ny-1", title: "Approve deployment?", state: .question,
            message: "Deploy TF 233 to TestFlight?", hostId: "s1", hostName: "Mac mini"
        )
        let pinnedConv = HomeTestSupport.treeConversation(
            "pin-1", title: "Astra coordinator", activity: "idle",
            updatedAt: now.addingTimeInterval(-300)
        )
        let spaceIdleOld = HomeTestSupport.treeConversation(
            "sp-1", title: "Docs cleanup", activity: "done",
            updatedAt: now.addingTimeInterval(-2 * 24 * 3600)
        )
        let shellConv = HomeTestSupport.treeConversation(
            "sh-1", title: "zsh", activity: nil, agent: nil,
            updatedAt: now.addingTimeInterval(-600)
        )
        let workingRemote = HomeTestSupport.treeConversation(
            "wk-1", title: "Implement W1-Home", activity: "working",
            message: "Running swift test", updatedAt: now.addingTimeInterval(-120)
        )

        let s1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [pinnedConv], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "hc:sp1", label: "Shinphony", kind: .hcSpace, conversations: [spaceIdleOld], subtitle: "herdr"),
            TreeGroup(id: "shells", label: "Shells", kind: .shells, conversations: [shellConv]),
        ])
        let s2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "hc:sp2", label: "herdr-core", kind: .hcSpace, conversations: [workingRemote], subtitle: "herdr"),
        ])

        let input = HomeTestSupport.input(
            entries: [needsYouEntry],
            tree: ConversationTree(machines: [s1, s2]),
            expandedMachines: ["s1", "s2"],
            layout: .list
        )
        let snap = HomeListSnapshot.build(input)

        XCTAssertEqual(
            Array(snap.sections.prefix(4).map(\.id)),
            ["needs-you", "pinned", "working", "computers:s1"]
        )
        XCTAssertEqual(snap.sections[0].title, "Needs You")
        XCTAssertEqual(snap.sections[1].title, "Pinned")
        XCTAssertEqual(snap.sections[2].title, "Working")
        XCTAssertEqual(snap.sections[3].title, "Computers")

        let pinnedSectionIds = snap.sections.first { $0.id == "pinned" }?.items.compactMap { $0.tree?.id } ?? []
        XCTAssertEqual(pinnedSectionIds, ["pin-1"])
        let computerS1Ids = snap.sections.first { $0.id == "computers:s1" }?.items.compactMap { $0.tree?.id } ?? []
        XCTAssertFalse(computerS1Ids.contains("pin-1"))

        let shellsHeader = snap.allItems.first { $0.kind == .otherTerminals }
        XCTAssertEqual(shellsHeader?.isExpanded, false)
        XCTAssertFalse(snap.allItems.contains { $0.tree?.id == "sh-1" })

        XCTAssertFalse(snap.allItems.contains { $0.id.hasPrefix("older:") })
    }

    func testExpandableHistorySectionSortsNewestFirstFormatsExitStatusesAndRoutesHistorySelection() throws {
        let exitedOk = RemoteSessionTarget(
            manager: .hc, name: "t8", directory: "/Volumes/work/repos/Shinphony",
            agent: "claude", observedAt: now.addingTimeInterval(-900),
            hcSpace: "Shinphony", hcSpaceId: "sp1",
            hcState: "finished", hcFinishedMs: Int(now.addingTimeInterval(-900).timeIntervalSince1970 * 1000),
            hcExitCode: 0, hcReason: "exited", hcName: "Release notes polish",
            displayName: "Release notes polish"
        )
        let exitedFail = RemoteSessionTarget(
            manager: .hc, name: "t9", directory: "/Volumes/work/repos/herdr",
            agent: "codex", observedAt: now.addingTimeInterval(-180),
            hcSpace: "herdr-core", hcSpaceId: "sp2",
            hcState: "finished", hcFinishedMs: Int(now.addingTimeInterval(-180).timeIntervalSince1970 * 1000),
            hcExitCode: 2, hcReason: "exited", hcName: "Migration check",
            displayName: "Migration check"
        )
        let tree = ConversationTree.build([
            MachineTreeInput(
                server: HomeTestSupport.server("s1", "Mac mini"), connected: true,
                open: [OpenConversation(id: "sh-1", title: "zsh")],
                discovered: [exitedOk]
            ),
            MachineTreeInput(server: HomeTestSupport.server("s2", "Studio"), connected: true, discovered: [exitedFail]),
        ])

        var collapsedInput = HomeTestSupport.input(tree: tree, expandedMachines: ["s1", "s2"], layout: .cards)
        let collapsed = HomeListSnapshot.build(collapsedInput)
        let historySection = try XCTUnwrap(collapsed.sections.first { $0.id == "history" })
        XCTAssertEqual(historySection.title, "History")
        XCTAssertEqual(historySection.items.map { $0.kind }, [HomeListItemKind.historyHeader])
        XCTAssertEqual(historySection.items.first?.title, "2 finished sessions")
        XCTAssertEqual(historySection.items.first?.isExpanded, false)

        collapsedInput.historyExpanded = true
        let expanded = HomeListSnapshot.build(collapsedInput)
        let historyRows = expanded.sections.first { $0.id == "history" }?.items.filter { $0.kind == .treeRow } ?? []
        XCTAssertEqual(historyRows.map { $0.title }, ["Migration check", "Release notes polish"])
        XCTAssertEqual(historyRows.map { $0.selection }, ["history:s2/t9", "history:s1/t8"])
        XCTAssertEqual(historyRows[0].tree?.tone, .danger)
        XCTAssertEqual(historyRows[0].tree?.statusLine, "Exited (2) · herdr-core · Studio")
        XCTAssertEqual(historyRows[0].tree?.timeText, "3m")
        XCTAssertEqual(historyRows[1].tree?.tone, .idle)
        XCTAssertEqual(historyRows[1].tree?.statusLine, "Exited · Shinphony · Mac mini")
        XCTAssertEqual(historyRows[1].tree?.timeText, "15m")

        let searchHistory = filterHomeListInput(HomeTestSupport.input(tree: tree), query: "Migration check")
        XCTAssertTrue(searchHistory.historyExpanded)
        let searchShell = filterHomeListInput(HomeTestSupport.input(tree: tree), query: "zsh")
        XCTAssertTrue(searchShell.expandedGroups.contains("s1/shells"))
    }

    func testTreeRowUnreadTurnAndNonDuplicatedHostSubtitle() {
        let unreadTarget = RemoteSessionTarget(
            manager: .hc, name: "t5", directory: "/Volumes/work/repos/Shinphony",
            agent: "agy", activity: "done",
            observedAt: now.addingTimeInterval(-240),
            hcSpace: "Shinphony", hcPinned: true, hcMessage: "All tests passed",
            hcState: "live", hcStatusMs: Int(now.addingTimeInterval(-240).timeIntervalSince1970 * 1000),
            hcTitle: "Codex — Auto", hcTurn: 4, hcSeenTurn: 2, hcName: "Review PR #784",
            displayName: "Review PR #784"
        )
        let conv = TreeConversation(
            id: "hc:t5", title: "Review PR #784", target: unreadTarget, agent: "agy",
            activity: "done", message: "All tests passed", updatedAt: unreadTarget.observedAt
        )

        let underComputer = homeTreeRowData(conv, hostName: "Mac mini", now: now, serverId: "s1", showsHostName: false)
        XCTAssertTrue(underComputer.unread)
        XCTAssertEqual(underComputer.tone, .idle)
        XCTAssertEqual(underComputer.timeText, "4m")
        XCTAssertEqual(underComputer.statusLine, "Done")
        XCTAssertFalse(underComputer.statusLine.contains("Mac mini"))
        XCTAssertEqual(underComputer.hcPinned, true)
        XCTAssertEqual(underComputer.hcAddress, "t5")

        let crossMachine = homeTreeRowData(
            conv, hostName: "Mac mini", now: now, serverId: "s1", showsHostName: true, contextLabel: "Shinphony"
        )
        XCTAssertEqual(crossMachine.statusLine, "Done · Shinphony · Mac mini")
    }

    func testUnnamedHcSpaceSessionIgnoresGeneratedHcTitle() {
        let unnamed = RemoteSessionTarget(
            manager: .hc, name: "t6", directory: "/Volumes/work/repos/Shinphony",
            agent: "codex", activity: "working",
            observedAt: now.addingTimeInterval(-60),
            hcSpace: "Shinphony", hcSpaceId: "sp1",
            hcState: "live", hcStatusMs: Int(now.addingTimeInterval(-60).timeIntervalSince1970 * 1000),
            hcTitle: "Codex — Noisy Auto Title"
        )
        let tree = ConversationTree.build([
            MachineTreeInput(server: HomeTestSupport.server("s1", "Mac mini"), connected: true, discovered: [unnamed]),
        ])
        let snap = HomeListSnapshot.build(HomeTestSupport.input(tree: tree, expandedMachines: ["s1"], layout: .list))
        let row = snap.allItems.first { $0.tree?.hcAddress == "t6" }
        XCTAssertEqual(row?.title, "Shinphony")
    }
}
