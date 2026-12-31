import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// Phase 2 (#835) Tier A renders: a mixed 8-pin dataset (4 hc + 2 tmux + 2 Rex) across iPhone Cards, iPhone List,
/// iPad Dashboard + sidebar and a Duo unfolded grid, each at Light / Dark × Large / AX3.
/// A test-only container that draws the iPad sidebar and Dashboard side by side (a `UISplitViewController` cannot be
/// hosted off-screen cleanly), so one Tier A PNG shows the whole iPad Home.
@MainActor
final class HomeSplitSceneController: UIViewController {
    let sidebar: UIViewController
    let dashboard: UIViewController

    init(sidebar: UIViewController, dashboard: UIViewController) {
        self.sidebar = sidebar
        self.dashboard = dashboard
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func viewDidLoad() {
        super.viewDidLoad()
        for child in [sidebar, dashboard] {
            addChild(child)
            view.addSubview(child.view)
            child.didMove(toParent: self)
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = view.bounds.width
        let left = min(380, width * 0.4)
        sidebar.view.frame = CGRect(x: 0, y: 0, width: left, height: view.bounds.height)
        dashboard.view.frame = CGRect(x: left, y: 0, width: width - left, height: view.bounds.height)
    }
}

@MainActor
final class HomePhase2RenderTests: XCTestCase {
    private static let now = HomeTestSupport.now

    private static func tmux(_ name: String, pid: Int, session: String, created: Int) -> RemoteSessionTarget {
        RemoteSessionTarget(manager: .tmux, name: name, sessionId: session, serverPid: pid, sessionCreated: created)
    }

    private static func rex(_ block: String, instance: String) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .rex, name: block, rexInstanceId: instance,
            rexSessionId: "session:22222222-2222-2222-2222-222222222222", rexSocket: "/tmp/rex.sock")
    }

    private static func hc(_ id: String, _ title: String, _ index: Int) -> TreeConversation {
        HomeTestSupport.treeConversation(
            id, title: title, activity: "idle", isOpen: index <= 4,
            updatedAt: now.addingTimeInterval(Double(-30 * index)))
    }

    /// 4 hc pins (the tree's `.pinned` groups) plus 2 tmux + 2 Rex pins (stored records).
    private static func input(layout: HomeLayout) -> HomeListInput {
        let tmuxTargets = [
            tmux("build", pid: 1, session: "$1", created: 100),
            tmux("deploy", pid: 1, session: "$2", created: 200),
        ]
        let tmuxConversations = tmuxTargets.map { TreeConversation(id: "\($0.identity):w0", title: $0.name, target: $0) }
        let rexTargets = [
            rex("block:aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", instance: "11111111-1111-1111-1111-111111111111"),
            rex("block:bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", instance: "33333333-3333-3333-3333-333333333333"),
        ]
        let rexConversations = rexTargets.map { TreeConversation(id: $0.identity, title: "Rex block", target: $0) }
        let m1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                hc("hc1", "Release notes polish", 1), hc("hc2", "Astra coordinator", 2),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "tmux:build", label: "build", kind: .tmuxSession, conversations: [tmuxConversations[0]]),
            TreeGroup(id: "rex:s1", label: "session", kind: .other, conversations: [rexConversations[0]]),
        ])
        let m2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                hc("hc3", "Migration check", 3), hc("hc4", "Deploy watch", 4),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "tmux:deploy", label: "deploy", kind: .tmuxSession, conversations: [tmuxConversations[1]]),
            TreeGroup(id: "rex:s2", label: "session", kind: .other, conversations: [rexConversations[1]]),
        ])
        let records = [
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: tmuxTargets[0].identity), source: .local, rank: 0, shortTitle: "build"),
            HomePinRecord(key: HomeTargetKey(serverID: "s1", identity: rexTargets[0].identity), source: .local, rank: 1, shortTitle: "Rex block"),
            HomePinRecord(key: HomeTargetKey(serverID: "s2", identity: tmuxTargets[1].identity), source: .local, rank: 2, shortTitle: "deploy"),
            HomePinRecord(key: HomeTargetKey(serverID: "s2", identity: rexTargets[1].identity), source: .local, rank: 3, shortTitle: "Rex block"),
        ]
        let recents = ["hc1", "hc2", "hc3", "hc4"].enumerated().map { index, id in
            RecentCandidate(
                id: id, serverId: index < 2 ? "s1" : "s2",
                focusedAt: now.addingTimeInterval(Double(-30 * (index + 1))), connected: true)
        }
        var input = HomeTestSupport.input(
            tree: ConversationTree(machines: [m1, m2]), recent: recents,
            expandedMachines: ["s1", "s2"], layout: layout)
        input.homePinRecords = records
        return input
    }

    private func scene(_ name: String, theme: ShinTheme) -> (vc: UIViewController, size: CGSize) {
        switch name {
        case "iphone-list":
            let vc = HomeListViewController(theme: theme)
            vc.apply(Self.input(layout: .list))
            return (vc, HostRender.Device.iPhone.size)
        case "ipad-dashboard":
            let sidebar = HomeListViewController(theme: theme)
            sidebar.presentationOverride = .sidebar
            sidebar.apply(Self.input(layout: .cards))
            let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
            dashboard.apply(Self.input(layout: .cards))
            return (HomeSplitSceneController(sidebar: sidebar, dashboard: dashboard), HostRender.Device.iPad.size)
        case "duo-unfolded":
            let vc = HomeListViewController(theme: theme)
            vc.hinges = [540...566]
            vc.apply(Self.input(layout: .cards))
            return (vc, CGSize(width: 1114, height: 834))
        default:
            let vc = HomeListViewController(theme: theme)
            vc.apply(Self.input(layout: .cards))
            return (vc, HostRender.Device.iPhone.size)
        }
    }

    private func render(
        _ vc: UIViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory, name: String
    ) throws {
        let data = try HostRender.png(of: vc, size: size, theme: theme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    func testPhase2MultiPinRenders() throws {
        for name in ["iphone-cards", "iphone-list", "ipad-dashboard", "duo-unfolded"] {
            for (themeName, theme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                                  ("light", ShinTheme.appLight, HostRender.Theme.light)] {
                for (label, category) in [("large", UIContentSizeCategory.large),
                                          ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    let (vc, size) = scene(name, theme: theme)
                    _ = HostRender.host(vc, size: size, theme: hostTheme, contentSizeCategory: category)
                    var lists: [HomeListViewController] = []
                    if let list = vc as? HomeListViewController { lists = [list] }
                    else if let split = vc as? HomeSplitSceneController { lists = [split.dashboard].compactMap { $0 as? HomeListViewController } }
                    for list in lists where list.presentation != .sidebar {
                        list.collectionView.layoutIfNeeded()
                        let pins = list.snapshot.sections.first { $0.id == "pinned" }?.items ?? []
                        XCTAssertEqual(pins.count, 8, "\(name) \(themeName) \(label): 8/8 pins")
                        let ids = list.snapshot.allItems.map(\.id)
                        XCTAssertEqual(Set(ids).count, ids.count, "\(name) \(themeName) \(label): no duplicate ids")
                        if name == "duo-unfolded" {
                            let hinge = 540.0...566.0
                            let attributes = list.collectionView.collectionViewLayout.layoutAttributesForElements(
                                in: list.collectionView.bounds) ?? []
                            for attribute in attributes where attribute.representedElementCategory == .cell {
                                let frame = attribute.frame
                                XCTAssertTrue(
                                    frame.maxX <= hinge.lowerBound + 0.5 || frame.minX >= hinge.upperBound - 0.5,
                                    "\(name) \(themeName) \(label): cell \(frame) crosses the Duo hinge \(hinge)")
                            }
                        }
                    }
                    try render(
                        vc, size: size, theme: hostTheme, category: category,
                        name: "phase2-multi-pin-\(name)-\(themeName)-\(label)")
                }
            }
        }
    }
}
#endif
