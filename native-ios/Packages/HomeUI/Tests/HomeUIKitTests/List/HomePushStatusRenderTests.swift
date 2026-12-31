import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// NR-99c tier A: Home rows with the pushed state (Working, Done, Approval, Failed) and a note line, the Needs you
/// section, the session-list note; iPhone, Dark and Light. U-4: a row keeps its height when its state changes.
@MainActor
final class HomePushStatusRenderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_763_531_600)
    private let states: [(AgentState, String, String)] = [
        (.working, "working", "Reindexing the conversation tree"),
        (.done, "done", "Reindexed 3 files in 12 s"),
        (.approval, "approval", "Run git push origin nr-99c?"),
        (.failed, "failed", "Build failed: 2 errors in HomeUI"),
    ]

    private func server() -> ServerProfile {
        ServerProfile(id: "mac-mini", name: "Mac mini", host: "192.0.2.10", port: 22, username: "dev")
    }

    /// One hc session per state, each with its pushed note, plus a route-less question (Needs you).
    private func input(_ only: AgentState? = nil, note: HomeListNote? = nil) -> HomeListInput {
        let picked = states.filter { only == nil || $0.0 == only }
        let targets = picked.enumerated().map { index, state in
            RemoteSessionTarget(manager: .hc, name: "t\(index + 2)",
                                observedAt: now.addingTimeInterval(-900), hcSpace: "shinsoku", displayName: "agent-\(state.1)")
        }
        let tree = ConversationTree.build([MachineTreeInput(server: server(), connected: true, discovered: targets)])
        let store = AgentInventoryStore(clock: { [now] in now })
        for (index, state) in picked.enumerated() {
            let route = AgentRouteContext(title: "agent-\(state.1)", session: "default", thread: "th-\(index)",
                                          route: "e\(index)", multiplexer: "hc", window: "t\(index + 2)")
            store.recordPush("mac-mini", AgentPushInput(
                hostId: "mac-mini", eventId: "e\(index)", status: state.0 == .failed ? "failed" : "completed",
                agent: "claude", context: route, category: category(state.0), at: now.addingTimeInterval(-60),
                body: state.2), planRoute: route, now: now.addingTimeInterval(-60))
        }
        if only == nil {
            store.recordPush("mac-mini", AgentPushInput(
                hostId: "mac-mini", eventId: "q1", status: "attention", project: "Shinsoku",
                questionText: "Which branch should I rebase onto?", agent: "codex", category: "question",
                session: "s-q", at: now.addingTimeInterval(-30)), now: now.addingTimeInterval(-30))
        }
        let result = HomePushStatus.apply(tree, views: ["mac-mini": store.viewFor("mac-mini", now: now)])
        return HomeListInput(entries: result.needsYou, tree: result.tree, now: now, expandedMachines: ["mac-mini"],
                             listNote: note)
    }

    private func category(_ state: AgentState) -> String {
        switch state {
        case .working: return "task_started"
        case .done: return "task_complete"
        case .approval: return "approval_required"
        default: return "error"
        }
    }

    private func rowHeight(_ state: AgentState) throws -> CGFloat {
        let vc = HomeListViewController(theme: .shinphonyDark)
        vc.apply(input(state))
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.collectionView.layoutIfNeeded()
        let item = try XCTUnwrap(vc.snapshot.allItems.first { $0.kind == .treeRow })
        let path = try XCTUnwrap(vc.indexPath(ofItemId: item.id))
        return try XCTUnwrap(vc.collectionView.layoutAttributesForItem(at: path)).frame.height
    }

    func testARowKeepsItsHeightAcrossWorkingDoneApprovalAndFailed() throws {
        let heights = try states.map { try rowHeight($0.0) }
        XCTAssertEqual(Set(heights).count, 1, "row heights \(heights)")
        XCTAssertGreaterThanOrEqual(heights[0], ShinHitSize.touch)
    }

    func testTheRowsSayTheirStateAndNote() {
        let items = HomeListSnapshot.build(input()).allItems
        let rows = items.compactMap(\.tree).filter { $0.hcAddress != nil }
        // The same session is listed once compactly under Working and again under its computer (the directory);
        // the pushed states are the distinct set.
        XCTAssertEqual(Set(rows.map(\.activityLabel)), ["Approval", "Done", "Failed", "Working"])
        XCTAssertTrue(rows.allSatisfy { ($0.message ?? "").isEmpty == false })
        XCTAssertTrue(items.contains { $0.kind == .needsYouRow || $0.kind == .needsYouCard })
    }

    func testHostRendersPushStatusDarkAndLight() throws {
        var written = 0
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
            for (label, note) in [("rows", nil as HomeListNote?),
                                  ("list-note", HomeListNote(hostId: "mac-mini", text: taskSessionGoneLine, prefer: .hc))] {
                let vc = HomeListViewController(theme: theme)
                vc.apply(input(note: note))
                let name = "nr99c-home-push-\(label)-iphone-\(themeName)"
                let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: .large)
                XCTAssertGreaterThan(data.count, 3000, name)
                if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 4) }
    }
}
#endif
