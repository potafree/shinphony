import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class HomeHerdrMobileUIKitTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_763_200_000)

    private func labeledView(tag: Int, in view: UIView) -> UIView? {
        if view.tag == tag { return view }
        for subview in view.subviews {
            if let found = labeledView(tag: tag, in: subview) { return found }
        }
        return nil
    }

    /// Rich multi-machine herdr-mobile Home fixture: Needs You + Working + Pinned (deduped, unread dot) + Computers & Spaces (collapsed Shells) + finished History.
    private static func richHerdrTree() -> ConversationTree {
        func ms(_ offsetSeconds: TimeInterval) -> Int {
            Int(now.addingTimeInterval(offsetSeconds).timeIntervalSince1970 * 1000)
        }
        let macServer = ServerProfile(id: "s1", name: "Mac mini", host: "mini.local", port: 22, username: "dev")
        let studioServer = ServerProfile(id: "s2", name: "Studio", host: "studio.local", port: 22, username: "dev")

        let macTargets: [RemoteSessionTarget] = [
            RemoteSessionTarget(
                manager: .hc, name: "t1", directory: "/Volumes/work/repos/Shinphony",
                agent: "agy", activity: "done",
                observedAt: now.addingTimeInterval(-180),
                hcSpace: "Shinphony", hcSpaceId: "sp1", hcPinned: true, hcMessage: "Wave 1 tracks active",
                hcState: "live", hcStatusMs: ms(-180),
                hcTurn: 7, hcSeenTurn: 5, hcName: "Astra coordinator",
                displayName: "Astra coordinator"
            ),
            RemoteSessionTarget(
                manager: .hc, name: "t2", directory: "/Volumes/work/repos/Shinphony-home-784",
                agent: "claude", activity: "working",
                observedAt: now.addingTimeInterval(-90),
                hcSpace: "Shinphony", hcSpaceId: "sp1", hcPinned: false, hcMessage: "Running HomeUI host tests",
                hcState: "live", hcStatusMs: ms(-90),
                hcTurn: 3, hcSeenTurn: 3, hcName: "W1-Home herdr layout",
                displayName: "W1-Home herdr layout"
            ),
            RemoteSessionTarget(
                manager: .hc, name: "t3", directory: "/Volumes/work/repos/Shinphony",
                agent: "pi", activity: "idle",
                observedAt: now.addingTimeInterval(-1500),
                hcSpace: "Shinphony", hcSpaceId: "sp1", hcPinned: false, hcMessage: "0 unported suites",
                hcState: "live", hcStatusMs: ms(-1500),
                hcTurn: 2, hcSeenTurn: 2, hcName: "Port ledger check",
                displayName: "Port ledger check"
            ),
            RemoteSessionTarget(
                manager: .hc, name: "t8", directory: "/Volumes/work/repos/Shinphony",
                agent: "claude",
                observedAt: now.addingTimeInterval(-2700),
                hcSpace: "Shinphony", hcSpaceId: "sp1",
                hcState: "finished", hcFinishedMs: ms(-2700),
                hcExitCode: 0, hcReason: "exited", hcName: "TF 232 delivery verification",
                displayName: "TF 232 delivery verification"
            ),
        ]

        let studioTargets: [RemoteSessionTarget] = [
            RemoteSessionTarget(
                manager: .hc, name: "t5", directory: "/Users/dev/herdr-core",
                agent: "codex", activity: "working",
                observedAt: now.addingTimeInterval(-60),
                hcSpace: "herdr-core", hcSpaceId: "sp2", hcPinned: false, hcMessage: "Testing 30% packet loss",
                hcState: "live", hcStatusMs: ms(-60),
                hcTurn: 4, hcSeenTurn: 4, hcName: "Mosh SSP transport",
                displayName: "Mosh SSP transport"
            ),
            RemoteSessionTarget(
                manager: .hc, name: "t9", directory: "/Users/dev/herdr-core",
                agent: "codex",
                observedAt: now.addingTimeInterval(-720),
                hcSpace: "herdr-core", hcSpaceId: "sp2",
                hcState: "finished", hcFinishedMs: ms(-720),
                hcExitCode: 1, hcReason: "exited", hcName: "Windows PTY smoke check",
                displayName: "Windows PTY smoke check"
            ),
        ]

        return ConversationTree.build([
            MachineTreeInput(
                server: macServer, connected: true,
                open: [OpenConversation(id: "sh-1", title: "zsh")],
                discovered: macTargets
            ),
            MachineTreeInput(server: studioServer, connected: true, discovered: studioTargets),
        ])
    }

    private static func richHerdrInput(layout: HomeLayout = .cards, historyExpanded: Bool = true) -> HomeListInput {
        let needsYou = HomeTestSupport.entry(
            "ny-1", title: "Approve TestFlight upload?", agent: "claude", state: .approval,
            message: "Upload build 233 to App Store Connect?",
            since: now.addingTimeInterval(-120), hostId: "s1", hostName: "Mac mini"
        )
        var input = HomeListInput(
            entries: [needsYou],
            tree: richHerdrTree(),
            now: now,
            expandedMachines: ["s1", "s2"]
        )
        input.layout = layout
        input.historyExpanded = historyExpanded
        return input
    }

    /// (f) .treeRow draws semantic colored status dots (success/warning/danger/idle) and omits duplicate computer name under a computer header.
    func testTreeRowDrawsSemanticStatusDotsAndOmitsDuplicateHostUnderComputerHeader() throws {
        let rows = [
            TreeConversation(id: "t-work", title: "Working task", agent: "claude", activity: "working", message: "Compiling", updatedAt: Self.now.addingTimeInterval(-120)),
            TreeConversation(id: "t-warn", title: "Blocked task", agent: "codex", activity: "blocked", message: "Approve?", updatedAt: Self.now.addingTimeInterval(-180)),
            TreeConversation(id: "t-fail", title: "Failed task", agent: "pi", activity: "error", message: "Exit 1", updatedAt: Self.now.addingTimeInterval(-240)),
            TreeConversation(id: "t-idle", title: "Idle task", agent: "agy", activity: "idle", updatedAt: Self.now.addingTimeInterval(-3600)),
        ]
        let machine = TreeMachine(
            server: ServerProfile(id: "s1", name: "Mac mini", host: "h", port: 22, username: "me"),
            connected: true,
            stateLabel: "Connected",
            groups: [TreeGroup(id: "hc:sp1", label: "Shinphony", kind: .hcSpace, conversations: rows)]
        )
        let theme = ShinTheme.appDark
        let vc = HomeListViewController(theme: theme)
        var input = HomeListInput(tree: ConversationTree(machines: [machine]), now: Self.now, expandedMachines: ["s1"])
        input.layout = .list
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 1000), theme: .dark)
        vc.collectionView.layoutIfNeeded()

        let expectedColors: [(String, UIColor)] = [
            ("tree:s1/hc:sp1/t-work", theme.success.uiColor),
            ("tree:s1/hc:sp1/t-warn", theme.warning.uiColor),
            ("tree:s1/hc:sp1/t-fail", theme.danger.uiColor),
            ("tree:s1/hc:sp1/t-idle", theme.textTertiary.uiColor),
        ]

        for (itemId, expectedDotColor) in expectedColors {
            let path = try XCTUnwrap(vc.indexPath(ofItemId: itemId), "missing \(itemId)")
            let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeListCell)
            let line2 = try XCTUnwrap(labeledView(tag: 105, in: cell.contentView) as? UILabel)
            let attr = try XCTUnwrap(line2.attributedText, "expected attributed status line with dot on \(itemId)")
            XCTAssertTrue(attr.string.hasPrefix("\u{25CF} "), "expected leading status dot on \(itemId), got '\(attr.string)'")
            let dotColor = attr.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
            XCTAssertEqual(dotColor, expectedDotColor, "wrong dot color on \(itemId)")
            XCTAssertFalse(attr.string.contains("Mac mini"), "computer name repeated inside row under computer header: '\(attr.string)'")
        }
    }

    func testUnreadTurnDotShellsAndHistoryToggleAndPinContextMenu() throws {
        let theme = ShinTheme.appDark
        let vc = HomeListViewController(theme: theme)
        let initial = Self.richHerdrInput(layout: .list, historyExpanded: false)
        vc.apply(initial)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 1450), theme: .dark)
        vc.collectionView.layoutIfNeeded()

        /// Pinned unread row shows accent gutter dot and semibold title.
        let pinnedItem = try XCTUnwrap(vc.snapshot.sections.first { $0.id == "pinned" }?.items.first)
        let pinnedPath = try XCTUnwrap(vc.indexPath(ofItemId: pinnedItem.id))
        let pinnedCell = try XCTUnwrap(vc.collectionView.cellForItem(at: pinnedPath) as? HomeListCell)
        let unreadDot = try XCTUnwrap(labeledView(tag: 104, in: pinnedCell.contentView))
        XCTAssertFalse(unreadDot.isHidden)
        XCTAssertEqual(unreadDot.backgroundColor, theme.accent.uiColor)

        /// Shells start collapsed, expand on tap, and survive fresh coordinator renders.
        XCTAssertFalse(vc.snapshot.allItems.contains { $0.title == "zsh" })
        let shellsPath = try XCTUnwrap(vc.indexPath(ofItemId: "group:s1/shells"))
        vc.selectItem(atSection: shellsPath.section, item: shellsPath.item)
        XCTAssertTrue(vc.snapshot.allItems.contains { $0.title == "zsh" })

        /// History starts collapsed, expands on tap, survives renders, and routes history:<serverId>/<address>.
        XCTAssertFalse(vc.snapshot.allItems.contains { $0.title == "Windows PTY smoke check" })
        let historyHeaderPath = try XCTUnwrap(vc.indexPath(ofItemId: "history-toggle"))
        vc.selectItem(atSection: historyHeaderPath.section, item: historyHeaderPath.item)
        let freshCoordinatorRender = HomeListInput(tree: Self.richHerdrTree(), now: Self.now)
        vc.apply(freshCoordinatorRender)
        XCTAssertTrue(vc.snapshot.allItems.contains { $0.title == "zsh" })
        let historyItem = try XCTUnwrap(vc.snapshot.allItems.first { $0.title == "Windows PTY smoke check" })
        let historyRowPath = try XCTUnwrap(vc.indexPath(ofItemId: historyItem.id))

        var selections: [String] = []
        vc.onSelect = { selections.append($0) }
        vc.selectItem(atSection: historyRowPath.section, item: historyRowPath.item)
        XCTAssertEqual(selections, ["history:s2/t9"])

        /// Context menu Pin/Unpin fires for live hc rows and is omitted on finished History rows.
        var pinCalls: [(HomePinMenuState, Bool)] = []
        vc.homePinState = { rowId in
            guard let item = vc.snapshot.allItems.first(where: { $0.tree?.id == rowId }),
                  let tree = item.tree, tree.isFinished == false, let serverId = tree.serverId,
                  let address = tree.hcAddress, let pinned = tree.hcPinned else { return nil }
            return HomePinMenuState(
                key: HomeTargetKey(serverID: serverId, identity: address), source: .hostHC, isPinned: pinned,
                hostName: tree.hostName, title: tree.title, isWindowRow: false, address: address)
        }
        vc.onSetHomePin = { state, desired in pinCalls.append((state, desired)) }

        let latestPinnedItem = try XCTUnwrap(vc.snapshot.sections.first { $0.id == "pinned" }?.items.first)
        let pinnedActions = vc.contextMenuActions(indexPath: try XCTUnwrap(vc.indexPath(ofItemId: latestPinnedItem.id)))
        XCTAssertTrue(pinnedActions.map(\.title).contains("Unpin from Home"))

        let unpinnedItem = try XCTUnwrap(
            vc.snapshot.sections.first { $0.id == "computers:s1" }?.items.first { $0.title == "W1-Home herdr layout" }
        )
        let unpinnedPath = try XCTUnwrap(vc.indexPath(ofItemId: unpinnedItem.id))
        let unpinnedActions = vc.contextMenuActions(indexPath: unpinnedPath)
        XCTAssertTrue(unpinnedActions.map(\.title).contains("Pin to Home"))

        let finishedActions = vc.contextMenuActions(indexPath: historyRowPath)
        XCTAssertEqual(finishedActions.map(\.title), ["Open", "Copy address"])
        XCTAssertNil(vc.trailingSwipeActions(indexPath: historyRowPath))
        _ = pinCalls
    }

    func testUnnamedHcSpaceSessionRendersSpaceNameEvenWhenHcTitlePopulated() throws {
        let target = RemoteSessionTarget(
            manager: .hc, name: "t7u", directory: "/Volumes/work/repos/Shinphony",
            agent: "codex", activity: "working",
            observedAt: Self.now.addingTimeInterval(-30),
            hcSpace: "Shinphony", hcSpaceId: "sp1",
            hcState: "live", hcStatusMs: Int(Self.now.addingTimeInterval(-30).timeIntervalSince1970 * 1000),
            hcTitle: "Codex — Auto Generated Title"
        )
        let tree = ConversationTree.build([
            MachineTreeInput(
                server: ServerProfile(id: "s1", name: "Mac mini", host: "mini.local", port: 22, username: "dev"),
                connected: true, discovered: [target]
            ),
        ])
        let vc = HomeListViewController(theme: .appDark)
        var input = HomeListInput(tree: tree, now: Self.now, expandedMachines: ["s1"])
        input.layout = .list
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 900), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        let item = try XCTUnwrap(vc.snapshot.allItems.first { $0.tree?.hcAddress == "t7u" })
        XCTAssertEqual(item.title, "Shinphony")
    }

    func testHerdrMobileHomePassesAccessibilityAuditAtAX3AndAX5() {
        for layout in HomeLayout.allCases {
            let reports = AccessibilityAudit.matrix("w1-herdr-home-\(layout.rawValue)") {
                let vc = HomeListViewController(theme: .appDark)
                vc.apply(Self.richHerdrInput(layout: layout, historyExpanded: true))
                return vc
            }
            for report in reports where !report.isClean {
                XCTFail(report.detail())
            }
        }
    }

    func testHostRendersHerdrMobileHomeDarkLightAndAX3() async throws {
        let baseInput = Self.richHerdrInput(layout: .cards, historyExpanded: true)
        let built = HomeListSnapshot.build(baseInput)
        var snapshots: [String: HomeSnapshot] = [:]
        for item in built.allItems where item.kind == .sessionCard {
            if let sessionId = item.card?.sessionId, item.title == "W1-Home herdr layout" {
                snapshots[sessionId] = HomeSnapshot(
                    data: HomeR2aRenderTests.terminalImage(0),
                    capturedAt: Self.now.addingTimeInterval(-90)
                )
            }
        }
        let provider = FakeHomeSnapshots(snapshots)

        for (themeName, theme, hostTheme) in [
            ("dark", ShinTheme.appDark, HostRender.Theme.dark),
            ("light", ShinTheme.appLight, HostRender.Theme.light),
        ] {
            for layout in HomeLayout.allCases {
                for (sizeLabel, category, height) in [
                    ("default", UIContentSizeCategory.large, CGFloat(1420)),
                    ("ax3", UIContentSizeCategory.accessibilityExtraExtraExtraLarge, CGFloat(3400)),
                ] {
                    let vc = HomeListViewController(theme: theme)
                    vc.apply(Self.richHerdrInput(layout: layout, historyExpanded: true))
                    let renderSize = CGSize(width: 393, height: height)
                    HostRender.host(vc, size: renderSize, theme: hostTheme, contentSizeCategory: category)
                    vc.snapshots = provider
                    await vc.loadSnapshots()
                    vc.collectionView.layoutIfNeeded()
                    let name = "w1-home-\(layout.rawValue)-\(themeName)-\(sizeLabel)"
                    let png = try HostRender.png(of: vc, size: renderSize, theme: hostTheme, contentSizeCategory: category)
                    XCTAssertGreaterThan(png.count, 5000, name)
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(png, name: name, to: directory)
                    }
                    if sizeLabel == "ax3" {
                        vc.collectionView.layoutIfNeeded()
                        let bottom = max(0, vc.collectionView.contentSize.height - vc.collectionView.bounds.height)
                        if bottom > 0 {
                            vc.collectionView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                            vc.collectionView.layoutIfNeeded()
                            let scrolledName = "\(name)-scrolled"
                            let scrolledPng = try HostRender.png(
                                of: vc, size: renderSize, theme: hostTheme, contentSizeCategory: category
                            )
                            XCTAssertGreaterThan(scrolledPng.count, 5000, scrolledName)
                            if let directory = HostRender.outputDirectory {
                                try HostRender.write(scrolledPng, name: scrolledName, to: directory)
                            }
                        }
                    }
                }
            }
        }
    }
}
#endif
