import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinL10n
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class HomeRenameMenuUIKitTests: XCTestCase {
    func testRenameAppearsForActiveOpenAndUnopenedSessionsAndOmitsHeaderAndFinished() throws {
        let openTarget = RemoteSessionTarget(
            manager: .hc, name: "t1", agent: "codex", activity: "working",
            hcCoreId: "c1", hcCreatedMs: 1, hcSpace: "Work", hcName: "Open HC")
        let unopenedTarget = RemoteSessionTarget(
            manager: .hc, name: "t2", agent: "claude", activity: "idle",
            hcCoreId: "c1", hcCreatedMs: 2, hcSpace: "Work", hcName: "Unopened HC")
        let finishedTarget = RemoteSessionTarget(
            manager: .hc, name: "t3", agent: "claude", activity: "done",
            hcCoreId: "c1", hcCreatedMs: 3, hcSpace: "Work",
            hcState: "finished", hcFinishedMs: 100, hcExitCode: 0, hcName: "Finished HC")
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me")
        let tree = ConversationTree.build([
            MachineTreeInput(
                server: server, connected: true,
                open: [OpenConversation(id: "tab-1", title: "Open Custom", target: openTarget, hasCustomTitle: true)],
                discovered: [openTarget, unopenedTarget, finishedTarget])
        ])

        let vc = HomeListViewController(theme: .appDark)
        var calls: [(String, String?, String)] = []
        vc.onComputerAction = { _, _ in }
        vc.onRenameSession = { rowId, serverId, title in
            calls.append((rowId, serverId, title))
        }
        vc.openSessionStateScoped = { _, rowId in
            rowId == openTarget.identity ? HomeOpenSessionState(keptInBackground: false) : nil
        }

        var input = HomeTestSupport.input(tree: tree, expandedMachines: ["s1"], layout: .list)
        input.historyExpanded = true
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()

        let headerItem = try XCTUnwrap(vc.snapshot.allItems.first { $0.kind == .computerHeader })
        let headerActions = vc.contextMenuActions(indexPath: try XCTUnwrap(vc.indexPath(ofItemId: headerItem.id)))
        XCTAssertFalse(headerActions.map(\.title).contains(L10n.Common.rename))

        let openItem = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.id == openTarget.identity })
        let openActions = vc.contextMenuActions(indexPath: try XCTUnwrap(vc.indexPath(ofItemId: openItem.id)))
        XCTAssertEqual(Array(openActions.prefix(3).map(\.title)), [L10n.Home.open, L10n.Common.rename, L10n.Home.copyAddress])
        let openRename = try XCTUnwrap(openActions.first { $0.title == L10n.Common.rename })
        XCTAssertEqual(openRename.image, UIImage(systemName: "pencil"))
        openRename.performWithSender(nil, target: nil)

        let unopenedItem = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.id == unopenedTarget.identity })
        let unopenedActions = vc.contextMenuActions(indexPath: try XCTUnwrap(vc.indexPath(ofItemId: unopenedItem.id)))
        XCTAssertEqual(Array(unopenedActions.prefix(3).map(\.title)), [L10n.Home.open, L10n.Common.rename, L10n.Home.copyAddress])
        try XCTUnwrap(unopenedActions.first { $0.title == L10n.Common.rename }).performWithSender(nil, target: nil)

        let finishedItem = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.id == finishedTarget.identity })
        let finishedActions = vc.contextMenuActions(indexPath: try XCTUnwrap(vc.indexPath(ofItemId: finishedItem.id)))
        XCTAssertFalse(finishedActions.map(\.title).contains(L10n.Common.rename))

        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].0, openTarget.identity)
        XCTAssertEqual(calls[0].1, "s1")
        XCTAssertEqual(calls[0].2, "Open Custom")
        XCTAssertEqual(calls[1].0, unopenedTarget.identity)
        XCTAssertEqual(calls[1].1, "s1")
        XCTAssertEqual(calls[1].2, "Unopened HC")
    }

    func testLiveTmuxWithWindowsShowsCustomTitleAndUnresolvablePushHidesRename() throws {
        let tmuxTarget = RemoteSessionTarget(
            manager: .tmux, name: "api", sessionId: "$1", serverPid: 100, sessionCreated: 500)
        let pushConversation = TreeConversation(id: "push:evt-1", title: "Background notification")
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me")
        let tree = ConversationTree.build(
            [MachineTreeInput(
                server: server, connected: true,
                discovered: [tmuxTarget],
                tmuxWindows: [TreeTmuxWindow(sessionName: "api", index: 0, name: "zsh", active: true, paneCount: 1)])],
            customTitles: ["s1": [tmuxTarget.withoutNotification().identity: "API Server"]]
        )
        var machines = tree.machines
        machines[0].groups.append(TreeGroup(id: "push", label: "From notifications", kind: .other, conversations: [pushConversation]))
        let pin = HomePinRecord(key: tmuxTarget.homePinKey(serverID: "s1"), source: .local, rank: 0, shortTitle: "api")

        let vc = HomeListViewController(theme: .appDark)
        var input = HomeTestSupport.input(tree: ConversationTree(machines: machines), expandedMachines: ["s1"], layout: .list)
        input.homePinRecords = [pin]
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()

        XCTAssertTrue(vc.snapshot.allItems.contains { $0.kind == .groupHeader && $0.title == "API Server" })
        let pinnedItem = try XCTUnwrap(vc.snapshot.sections.first { $0.id == "pinned" }?.items.first)
        XCTAssertEqual(pinnedItem.title, "API Server")

        let pushItem = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.id == "push:evt-1" })
        let pushActions = vc.contextMenuActions(indexPath: try XCTUnwrap(vc.indexPath(ofItemId: pushItem.id)))
        XCTAssertFalse(pushActions.map(\.title).contains(L10n.Common.rename))

        var allowed = false
        vc.canRenameSession = { serverId, rowId in
            allowed && serverId == "s1" && rowId == "\(tmuxTarget.identity):w0"
        }
        let tmuxRow = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.id == "\(tmuxTarget.identity):w0" })
        let tmuxPath = try XCTUnwrap(vc.indexPath(ofItemId: tmuxRow.id))
        XCTAssertFalse(vc.contextMenuActions(indexPath: tmuxPath).map(\.title).contains(L10n.Common.rename))
        allowed = true
        XCTAssertTrue(vc.contextMenuActions(indexPath: tmuxPath).map(\.title).contains(L10n.Common.rename))
    }

    func testHomeCustomTitleRendersHostPNG() throws {
        guard let output = HostRender.outputDirectory else { return }
        let hcTarget = RemoteSessionTarget(
            manager: .hc, name: "t1", agent: "codex", activity: "working",
            hcCoreId: "c1", hcCreatedMs: 1, hcSpace: "Work", hcName: "Original HC")
        let tmuxTarget = RemoteSessionTarget(
            manager: .tmux, name: "work", sessionId: "$1", serverPid: 100, sessionCreated: 500)
        let server = ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me")
        let pin = HomePinRecord(key: tmuxTarget.homePinKey(serverID: "s1"), source: .local, rank: 0, shortTitle: "work")
        let tree = ConversationTree.build(
            [MachineTreeInput(
                server: server, connected: true,
                discovered: [hcTarget, tmuxTarget],
                tmuxWindows: [TreeTmuxWindow(sessionName: "work", index: 0, name: "zsh", active: true, paneCount: 1)])],
            customTitles: [
                "s1": [
                    hcTarget.withoutNotification().identity: "Renamed HC Session",
                    tmuxTarget.withoutNotification().identity: "Renamed Tmux Session",
                ]
            ])
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            let vc = HomeListViewController(theme: theme)
            var input = HomeListInput(tree: tree, now: Date(timeIntervalSince1970: 1_763_250_000), expandedMachines: ["s1"])
            input.homePinRecords = [pin]
            vc.apply(input)
            let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: appearance)
            try HostRender.write(data, name: "session-rename-home-\(appearance.rawValue)", to: output)
        }
    }
}
#endif
