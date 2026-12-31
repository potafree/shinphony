import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// R7 renders (#702): the iPad split with the sidebar beside the dashboard, each in its own navigation controller as
/// the shell has them. Scenes: saved computers none connected (the B round-03 case), no computers, connected with
/// nothing open. 1366×1024 and 834×1194, App Light/Dark; AX3 for the offline scene.
@MainActor
final class HomeR7RenderTests: XCTestCase {
    final class PadSplit: UIViewController {
        let sidebar: UINavigationController
        let detail: UINavigationController
        let sidebarWidth: CGFloat = 320

        init(sidebar: HomeListViewController, dashboard: HomeListViewController) {
            self.sidebar = UINavigationController(rootViewController: sidebar)
            detail = UINavigationController(rootViewController: dashboard)
            self.sidebar.navigationBar.prefersLargeTitles = true
            detail.navigationBar.prefersLargeTitles = true
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            for child in [sidebar, detail] {
                addChild(child)
                view.addSubview(child.view)
                child.didMove(toParent: self)
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            sidebar.view.frame = CGRect(x: 0, y: 0, width: sidebarWidth, height: view.bounds.height)
            detail.view.frame = CGRect(x: sidebarWidth, y: 0, width: view.bounds.width - sidebarWidth, height: view.bounds.height)
        }
    }

    enum Scene: String, CaseIterable {
        case offline = "offline-computers", empty = "no-computers", connected = "connected-nothing-open"

        var input: HomeListInput {
            var input: HomeListInput
            switch self {
            case .offline:
                input = HomeR7DashboardUIKitTests.offlineInput()
            case .empty:
                input = HomeTestSupport.input()
            case .connected:
                let mini = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [])
                let studio = HomeTestSupport.treeMachine("s3", "Studio", groups: [])
                input = HomeTestSupport.input(tree: ConversationTree(machines: [mini, studio]))
            }
            input.layout = .cards
            return input
        }
    }

    private func render(scene: Scene, size: CGSize, theme: ShinTheme, hostTheme: HostRender.Theme,
                        category: UIContentSizeCategory, name: String) throws -> HomeListViewController {
        let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
        dashboard.title = "Home"
        dashboard.apply(scene.input)
        let sidebar = HomeListViewController(theme: theme)
        sidebar.presentationOverride = .sidebar
        sidebar.apply(scene.input)
        let split = PadSplit(sidebar: sidebar, dashboard: dashboard)
        HostRender.host(split, size: size, theme: hostTheme, contentSizeCategory: category)
        split.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()
        let data = try HostRender.png(of: split, size: size, theme: hostTheme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
        return dashboard
    }

    func testPadR7Renders() throws {
        let sizes: [(String, CGSize)] = [("1366x1024", CGSize(width: 1366, height: 1024)), ("834x1194", CGSize(width: 834, height: 1194))]
        for (themeName, theme, hostTheme) in [("light", ShinTheme.appLight, HostRender.Theme.light), ("dark", .appDark, .dark)] {
            for (sizeName, size) in sizes {
                for scene in Scene.allCases {
                    let dashboard = try render(scene: scene, size: size, theme: theme, hostTheme: hostTheme, category: .large,
                                               name: "r7-ipad-\(sizeName)-\(scene.rawValue)-\(themeName)")
                    XCTAssertNil(dashboard.navigationItem.searchController)
                    XCTAssertEqual(dashboard.navigationItem.largeTitleDisplayMode, .never)
                    switch scene {
                    case .offline: XCTAssertNotNil(dashboard.indexPath(ofItemId: "connect:s1"))
                    case .empty: XCTAssertNotNil(dashboard.indexPath(ofItemId: "empty-home"))
                    case .connected: XCTAssertNotNil(dashboard.indexPath(ofItemId: "start:s3"))
                    }
                }
                _ = try render(scene: .offline, size: size, theme: theme, hostTheme: hostTheme,
                               category: .accessibilityExtraExtraExtraLarge, name: "r7-ipad-\(sizeName)-offline-computers-\(themeName)-ax3")
            }
        }
    }
}
#endif
