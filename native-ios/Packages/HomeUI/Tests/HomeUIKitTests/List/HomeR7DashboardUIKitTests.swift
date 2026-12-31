import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// R7 (#702): the iPad detail is no second Home — no large title, no second search — and computers that are saved
/// but offline get a card each instead of "Add your first computer".
@MainActor
final class HomeR7DashboardUIKitTests: XCTestCase {
    nonisolated static func offlineInput() -> HomeListInput {
        let mini = HomeTestSupport.treeMachine("s1", "M3 Host", groups: [], connected: false, stateLabel: "Not connected")
        let lab = HomeTestSupport.treeMachine("s2", "Lab", groups: [], connected: false, stateLabel: ConversationTree.tapToConnectLabel)
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [mini, lab]))
        input.layout = .cards
        return input
    }

    private func dashboard(_ input: HomeListInput, width: CGFloat = 1366 - 320, category: UIContentSizeCategory = .large) -> HomeListViewController {
        let vc = HomeListViewController(theme: .appLight, presentation: .dashboard)
        vc.title = "Home" // as AppCoordinator sets it
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: width, height: 1000), theme: .light, contentSizeCategory: category)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    func testRegularDashboardHasNoLargeTitleAndNoSearch() {
        let vc = dashboard(Self.offlineInput())
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertNil(vc.navigationItem.searchController, "the sidebar owns the one search")
        XCTAssertTrue((vc.navigationItem.title ?? "").isEmpty, "no second 'Home' title")
        XCTAssertEqual(vc.title, "Home", "the controller keeps its name for accessibility and state restoration")
    }

    func testFullHomeAndSidebarKeepLargeTitleAndSearch() {
        for presentation in [HomePresentation.full, .sidebar] {
            let vc = HomeListViewController(theme: .appLight, presentation: presentation)
            _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .light)
            XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always)
            XCTAssertNotNil(vc.navigationItem.searchController)
            XCTAssertEqual(vc.navigationItem.title, "Home")
        }
    }

    func testSearchQueryIsReportedSoTheSidebarCanDriveTheDashboard() {
        let sidebar = HomeListViewController(theme: .appLight, presentation: .sidebar)
        let detail = dashboard(R2aFixture.input(entries: []))
        var queries: [String] = []
        sidebar.onSearchQueryChanged = { queries.append($0); detail.search($0) }
        sidebar.loadViewIfNeeded()
        sidebar.search("mac mini")
        XCTAssertEqual(queries, ["mac mini"])
        XCTAssertEqual(detail.searchQuery, "mac mini")
    }

    /// The wiring AppCoordinator installs: sidebar query → dashboard filter; ⌘F on the dashboard → sidebar field.
    func testLinkSearchDrivesTheDashboardFromTheSidebar() {
        let sidebar = HomeListViewController(theme: .appLight, presentation: .sidebar)
        let detail = dashboard(R2aFixture.input(entries: []))
        HomeListViewController.linkSearch(sidebar: sidebar, dashboard: detail)
        let nav = UINavigationController(rootViewController: sidebar)
        _ = HostRender.host(nav, size: CGSize(width: 320, height: 1000), theme: .light)
        sidebar.search("mac mini")
        XCTAssertEqual(detail.searchQuery, "mac mini")
        XCTAssertNotNil(detail.snapshot.sections.first { $0.id == "recent" }, "Mac mini's sessions stay")
        sidebar.search("zzz-nothing")
        XCTAssertNil(detail.snapshot.sections.first { $0.id == "recent" })
        // Search activation needs an on-screen window (pending B); prove the chain instead: detail ⌘F → sidebar
        // focusSearch, observed through the sidebar's own fallback once its field is taken away.
        var sidebarFocused = 0
        sidebar.navigationItem.searchController = nil
        sidebar.onFocusSearch = { sidebarFocused += 1 }
        detail.focusSearch()
        XCTAssertEqual(sidebarFocused, 1, "⌘F on the dashboard reaches the sidebar's focusSearch")
    }

    func testCommandFOnTheDashboardAsksTheSidebarSearch() {
        let vc = dashboard(Self.offlineInput())
        var asked = 0
        vc.onFocusSearch = { asked += 1 }
        vc.focusSearch()
        XCTAssertEqual(asked, 1)
    }

    func testOfflineComputerCardConnectsAndIsATallEnoughButton() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraExtraLarge] {
            let vc = dashboard(Self.offlineInput(), category: category)
            var connected: [String] = []
            vc.onConnectComputer = { connected.append($0) }
            for id in ["s1", "s2"] {
                let path = try XCTUnwrap(vc.indexPath(ofItemId: "connect:\(id)"))
                let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
                XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
                XCTAssertTrue(cell.accessibilityTraits.contains(.button))
                XCTAssertTrue(cell.accessibilityLabel?.contains(id == "s1" ? "Reconnect" : "Connect") ?? false, cell.accessibilityLabel ?? "")
                XCTAssertFalse(cell.titleLabel.isHidden)
                XCTAssertEqual(cell.titleLabel.text, id == "s1" ? "M3 Host" : "Lab")
                vc.collectionView(vc.collectionView, didSelectItemAt: path)
            }
            XCTAssertEqual(connected, ["s1", "s2"])
        }
    }

    func testComputerCardTextFitsItsFrameAtAX3() throws {
        let vc = dashboard(Self.offlineInput(), width: 834 - 320, category: .accessibilityExtraExtraExtraLarge)
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "connect:s1"))
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        cell.layoutIfNeeded()
        for label in [cell.titleLabel, cell.statusLabel, cell.actionLabel] where !label.isHidden {
            XCTAssertLessThanOrEqual(label.frame.maxY, cell.bounds.height + 0.5, label.text ?? "")
            XCTAssertGreaterThan(label.frame.height, 0, label.text ?? "")
        }
    }

    private func makeSplitBarGroups() -> [UIBarButtonItemGroup] {
        let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"))
        settings.accessibilityLabel = "Settings"
        let add = UIBarButtonItem(image: UIImage(systemName: "plus"))
        add.accessibilityLabel = "Add"
        return [UIBarButtonItemGroup(barButtonItems: [settings, add], representativeItem: nil)]
    }

    private func hostSplit(
        size: CGSize,
        idiom: UIUserInterfaceIdiom,
        theme: ShinTheme = .appDark,
        input: HomeListInput = R2aFixture.input(entries: [])
    ) -> (split: UISplitViewController, sidebarNav: UINavigationController, dashboardNav: UINavigationController,
          sidebar: HomeListViewController, dashboard: HomeListViewController) {
        let sidebar = HomeListViewController(theme: theme)
        sidebar.title = "Home"
        sidebar.barItemGroups = makeSplitBarGroups()
        sidebar.apply(input)
        let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
        dashboard.title = "Home"
        dashboard.barItemGroups = makeSplitBarGroups()
        dashboard.apply(input)
        HomeListViewController.linkSearch(sidebar: sidebar, dashboard: dashboard)

        let sidebarNav = UINavigationController(rootViewController: sidebar)
        sidebarNav.navigationBar.prefersLargeTitles = true
        let dashboardNav = UINavigationController(rootViewController: dashboard)
        dashboardNav.navigationBar.prefersLargeTitles = true

        let split = UISplitViewController(style: .doubleColumn)
        split.preferredSplitBehavior = .tile
        split.preferredDisplayMode = .oneBesideSecondary
        split.presentsWithGesture = false
        split.setViewController(sidebarNav, for: .primary)
        split.setViewController(dashboardNav, for: .secondary)
        split.traitOverrides.userInterfaceIdiom = idiom
        HostRender.host(split, size: size, theme: theme.isDark ? .dark : .light)
        split.view.layoutIfNeeded()
        sidebar.collectionView.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()
        return (split, sidebarNav, dashboardNav, sidebar, dashboard)
    }

    /// #882 (PR 1A): Duo unfolded (951x669, `.phone` idiom) drops LargeTitle on the `.sidebar` to a single 44pt
    /// inline bar aligned with `TerminalTopBar` (centerline 26 +/- 4pt) and tightens the Computers header to 36pt
    /// so the first `.computerHeader` cell starts at `minY <= 96pt` (down from 181pt).
    func testCompactHeightSidebarDropsLargeTitleAndAlignsTopBarWithTerminalTopBar() throws {
        let (split, sidebarNav, _, sidebar, _) = hostSplit(size: CGSize(width: 951, height: 669), idiom: .phone)
        XCTAssertTrue(sidebar.isCompactHeightSidebar)
        XCTAssertEqual(sidebar.presentation, .sidebar)
        XCTAssertEqual(sidebar.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertFalse(sidebarNav.navigationBar.prefersLargeTitles)
        XCTAssertFalse(sidebar.navigationItem.hidesSearchBarWhenScrolling)
        let titleItem = try XCTUnwrap(sidebar.navigationItem.leftBarButtonItem, "inline leading 'Home' item required")
        let titleView = try XCTUnwrap(titleItem.customView)
        let titleLabel = titleView as? UILabel ?? titleView.subviews.compactMap { $0 as? UILabel }.first
        XCTAssertEqual(titleLabel?.text, "Home")
        XCTAssertEqual(sidebarNav.additionalSafeAreaInsets.top, 4, accuracy: 0.5,
                       "4pt top clearance when safeAreaInsets.top < 4 aligns 44pt bar centerline with TerminalTopBar (26pt)")

        let barFrameInNav = sidebarNav.navigationBar.frame
        XCTAssertGreaterThanOrEqual(barFrameInNav.height, 44)
        XCTAssertLessThanOrEqual(barFrameInNav.height, 52, "compact sidebar bar must stay single-row (no LargeTitle)")
        #if targetEnvironment(macCatalyst)
        // Mac Catalyst 27 adds a 10pt macOS floating-sidebar top bezel above a 50pt bar; verify our 4pt clearance +
        // single-row bar height aligns within 26 +/- 4pt (4 + 50/2 = 29pt on Catalyst; 4 + 44/2 = 26pt on iOS Duo).
        let barCenterY = sidebarNav.additionalSafeAreaInsets.top + barFrameInNav.height / 2
        #else
        let effectiveBarMinY = barFrameInNav.minY + (sidebarNav.view.safeAreaInsets.top < 1 ? sidebarNav.additionalSafeAreaInsets.top : 0)
        let barCenterY = effectiveBarMinY + barFrameInNav.height / 2
        #endif
        XCTAssertEqual(barCenterY, 26, accuracy: 4,
                       "inline Home bar centerline must align with TerminalTopBar (26pt), got \(barCenterY) (height=\(barFrameInNav.height))")

        let computerPath = try XCTUnwrap(sidebar.snapshot.sections.enumerated().compactMap { sectionIndex, section -> IndexPath? in
            guard let itemIndex = section.items.firstIndex(where: { $0.kind == .computerHeader }) else { return nil }
            return IndexPath(item: itemIndex, section: sectionIndex)
        }.first)
        let computerCell = try XCTUnwrap(sidebar.collectionView.cellForItem(at: computerPath))
        let computerFrameInSplit = computerCell.convert(computerCell.bounds, to: split.view)
        XCTAssertLessThanOrEqual(computerFrameInSplit.minY, 96,
                                 "first .computerHeader must start at minY <= 96pt (was 181pt), got \(computerFrameInSplit.minY)")
    }

    /// Tiled two-column host for off-window Mac Catalyst PNG renders (same pattern as `HomeR7RenderTests.PadSplit`)
    /// so sidebar chrome and dashboard layout render side-by-side without `UISplitViewController`'s off-window overlap.
    private final class SplitChromeRenderHost: UIViewController {
        let sidebarNav: UINavigationController
        let dashboardNav: UINavigationController
        let sidebarWidth: CGFloat = 320

        init(sidebar: HomeListViewController, dashboard: HomeListViewController) {
            sidebarNav = UINavigationController(rootViewController: sidebar)
            dashboardNav = UINavigationController(rootViewController: dashboard)
            sidebarNav.navigationBar.prefersLargeTitles = true
            dashboardNav.navigationBar.prefersLargeTitles = true
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            for child in [sidebarNav, dashboardNav] {
                addChild(child)
                view.addSubview(child.view)
                child.didMove(toParent: self)
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            sidebarNav.view.frame = CGRect(x: 0, y: 0, width: sidebarWidth, height: view.bounds.height)
            dashboardNav.view.frame = CGRect(x: sidebarWidth, y: 0, width: view.bounds.width - sidebarWidth, height: view.bounds.height)
        }
    }

    /// #882 (PR 1A): Tier A host renders for Duo unfolded compact sidebar (951x669) and iPad split sidebar (1032x1376).
    func testDuoAndIPadSplitSidebarChromeRenders() throws {
        let configs: [(String, CGSize, UIUserInterfaceIdiom, ShinTheme)] = [
            ("duo-compact-sidebar-951x669-dark", CGSize(width: 951, height: 669), .phone, .appDark),
            ("duo-compact-sidebar-951x669-light", CGSize(width: 951, height: 669), .phone, .appLight),
            ("ipad-split-sidebar-1032x1376-dark", CGSize(width: 1032, height: 1376), .pad, .appDark),
            ("ipad-split-sidebar-1032x1376-light", CGSize(width: 1032, height: 1376), .pad, .appLight),
        ]
        for (name, size, idiom, theme) in configs {
            let input = R2aFixture.input(entries: [])
            let sidebar = HomeListViewController(theme: theme)
            sidebar.title = "Home"
            sidebar.presentationOverride = .sidebar
            sidebar.barItemGroups = makeSplitBarGroups()
            sidebar.apply(input)
            let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
            dashboard.title = "Home"
            dashboard.barItemGroups = makeSplitBarGroups()
            dashboard.apply(input)
            HomeListViewController.linkSearch(sidebar: sidebar, dashboard: dashboard)

            let host = SplitChromeRenderHost(sidebar: sidebar, dashboard: dashboard)
            host.traitOverrides.userInterfaceIdiom = idiom
            let style: HostRender.Theme = theme.isDark ? .dark : .light
            HostRender.host(host, size: size, theme: style)
            host.view.layoutIfNeeded()
            sidebar.collectionView.layoutIfNeeded()
            dashboard.collectionView.layoutIfNeeded()
            let data = try HostRender.png(of: host, size: size, theme: style)
            XCTAssertGreaterThan(data.count, 5000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: name, to: directory)
            }
        }
    }

    /// #882 (PR 1A): split-view `[Settings | +]` lives in primary `.sidebar` on both Duo unfolded (951x669) and
    /// iPad (1032x1376), `.dashboard` hides its empty secondary navigation bar beside `.sidebar`, and `.sidebar`
    /// shortens its search placeholder to `"Search sessions"` so it never truncates inside a 320pt sidebar.
    func testSidebarOwnsSettingsAndAddBarItemsAndTruncatesZeroSearchPlaceholder() {
        let cases: [(CGSize, UIUserInterfaceIdiom, Bool)] = [
            (CGSize(width: 951, height: 669), .phone, true),
            (CGSize(width: 1032, height: 1376), .pad, false),
        ]
        for (size, idiom, expectCompactSidebar) in cases {
            let (_, sidebarNav, dashboardNav, sidebar, dashboard) = hostSplit(size: size, idiom: idiom)
            XCTAssertEqual(sidebar.isCompactHeightSidebar, expectCompactSidebar, "\(size)")
            let sidebarLabels = sidebar.navigationItem.trailingItemGroups
                .flatMap(\.barButtonItems)
                .compactMap(\.accessibilityLabel)
            XCTAssertTrue(sidebarLabels.contains("Settings"), "sidebar must own Settings at \(size)")
            XCTAssertTrue(sidebarLabels.contains("Add"), "sidebar must own Add at \(size)")
            XCTAssertTrue(dashboard.navigationItem.trailingItemGroups.isEmpty,
                          "dashboard beside sidebar must not duplicate trailing bar items at \(size)")
            XCTAssertTrue(dashboardNav.isNavigationBarHidden,
                          "dashboard beside sidebar must hide empty secondary navigation bar at \(size)")
            XCTAssertEqual(sidebar.searchController.searchBar.placeholder, "Search sessions", "\(size)")
            let placeholderWidth = ("Search sessions" as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: 17)]).width
            XCTAssertLessThan(placeholderWidth, 200, "placeholder must fit without truncation inside 320pt sidebar")
            if !expectCompactSidebar {
                XCTAssertEqual(sidebar.navigationItem.largeTitleDisplayMode, .always)
                XCTAssertTrue(sidebarNav.navigationBar.prefersLargeTitles)
            }
        }
    }

    /// Rich 4-section fixture matching the iPad `store-130` dashboard layout: 3 Needs You, 6+ Continue Working,
    /// 3 Pinned rows, and 2 unclaimed Working rows.
    private static func fourSectionDashboardInput(recentCount: Int = 6) -> HomeListInput {
        let now = HomeTestSupport.now
        let entries = [
            HomeTestSupport.entry("ny-1", title: "cl · tidy error messages", state: .question,
                                  message: "Keep the old error codes as aliases?",
                                  since: now.addingTimeInterval(-60), hostId: "prod", hostName: "Production"),
            HomeTestSupport.entry("ny-2", title: "cx · run schema migration", state: .question,
                                  message: "Apply 0042_notes_fts.sql on staging?",
                                  since: now.addingTimeInterval(-120), hostId: "staging", hostName: "Staging"),
            HomeTestSupport.entry("ny-3", title: "cl · rotate webhook secret", state: .question,
                                  message: "Reload worker pool with the new secret?",
                                  since: now.addingTimeInterval(-180), hostId: "prod", hostName: "Production"),
        ]
        let prodRecents: [TreeConversation] = [
            TreeConversation(id: "cl-search", title: "cl · add search to notes", agent: "claude",
                             activity: "working", updatedAt: now.addingTimeInterval(-30), isOpen: true,
                             panes: [TreePane(id: "p1", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
            TreeConversation(id: "work", title: "work", agent: nil,
                             activity: "working", updatedAt: now.addingTimeInterval(-90), isOpen: true,
                             panes: [TreePane(id: "p2", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
        ]
        var extraConvs: [TreeConversation] = [
            TreeConversation(id: "cx-bench", title: "cx · benchmark fts query", agent: "codex",
                             activity: "working", updatedAt: now.addingTimeInterval(-120), isOpen: true,
                             panes: [TreePane(id: "p3", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
            TreeConversation(id: "api-logs", title: "api-logs", agent: nil,
                             activity: "working", updatedAt: now.addingTimeInterval(-240), isOpen: true,
                             panes: [TreePane(id: "p4", title: "zsh", directory: "/home/me/gateway", active: true)]),
            TreeConversation(id: "cx-rate", title: "cx · rate-limit uploads", agent: "codex",
                             activity: "done", updatedAt: now.addingTimeInterval(-360), isOpen: true,
                             panes: [TreePane(id: "p5", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
        ]
        for idx in 6..<recentCount {
            extraConvs.append(TreeConversation(
                id: "extra-\(idx)", title: "session-\(idx)", agent: idx.isMultiple(of: 2) ? "claude" : "codex",
                activity: "working", updatedAt: now.addingTimeInterval(Double(-400 - idx * 30)), isOpen: true,
                panes: [TreePane(id: "pe-\(idx)", title: "zsh", directory: "/home/me/app\(idx)", active: true)]))
        }
        let labPin = TreeConversation(id: "deploy-check-lab", title: "deploy-check", agent: nil,
                                      activity: "done", updatedAt: now.addingTimeInterval(-600), isOpen: true,
                                      panes: [TreePane(id: "pl1", title: "zsh", directory: "/home/alice/infra", active: true)])
        let working1 = TreeConversation(id: "work-tmux", title: "work", agent: nil,
                                        activity: "working", updatedAt: now.addingTimeInterval(-150), isOpen: false,
                                        panes: [TreePane(id: "pw1", title: "zsh", directory: "/home/me/fieldnotes", active: true)])
        let working2 = TreeConversation(id: "cl-index", title: "cl · index search corpus", agent: "claude",
                                        activity: "working", updatedAt: now.addingTimeInterval(-210), isOpen: false,
                                        panes: [TreePane(id: "pw2", title: "zsh", directory: "/home/me/fieldnotes", active: true)])
        let prod = HomeTestSupport.treeMachine("prod", "Production", groups: [
            TreeGroup(id: "g-pinned", label: "Pinned", kind: .pinned, conversations: prodRecents, pinned: true),
            TreeGroup(id: "g-hc", label: "fieldnotes", kind: .hcSpace, conversations: extraConvs),
            TreeGroup(id: "g-tmux", label: "work", kind: .tmuxSession, conversations: [working1]),
        ])
        let staging = HomeTestSupport.treeMachine("staging", "Staging", groups: [
            TreeGroup(id: "g-staging", label: "fieldnotes", kind: .hcSpace, conversations: [working2]),
        ])
        let lab = HomeTestSupport.treeMachine("lab", "Home Lab", groups: [
            TreeGroup(id: "g-lab-pin", label: "Pinned", kind: .pinned, conversations: [labPin], pinned: true),
        ])
        var recents: [RecentCandidate] = [
            RecentCandidate(id: "cl-search", serverId: "prod", focusedAt: now.addingTimeInterval(-30), connected: true),
            RecentCandidate(id: "work", serverId: "prod", focusedAt: now.addingTimeInterval(-90), connected: true),
            RecentCandidate(id: "cx-bench", serverId: "prod", focusedAt: now.addingTimeInterval(-120), connected: true),
            RecentCandidate(id: "api-logs", serverId: "prod", focusedAt: now.addingTimeInterval(-240), connected: true),
            RecentCandidate(id: "cx-rate", serverId: "prod", focusedAt: now.addingTimeInterval(-360), connected: true),
            RecentCandidate(id: "deploy-check-lab", serverId: "lab", focusedAt: now.addingTimeInterval(-600), connected: true),
        ]
        for idx in 6..<recentCount {
            recents.append(RecentCandidate(
                id: "extra-\(idx)", serverId: "prod",
                focusedAt: now.addingTimeInterval(Double(-400 - idx * 30)), connected: true))
        }
        var input = HomeTestSupport.input(
            entries: entries, tree: ConversationTree(machines: [prod, staging, lab]),
            recent: recents, expandedMachines: ["prod", "staging", "lab"], layout: .cards)
        for candidate in recents {
            let key = HomeSnapshotKey.resolve(serverID: candidate.serverId, targetIdentity: nil, sessionID: candidate.id)
            input.snapshotTimes[key] = candidate.focusedAt
            input.snapshotTimes[candidate.id] = candidate.focusedAt
        }
        return input
    }

    /// #883 (PR 1B): reproduces `DebugStoreDemoScenes.splitShell` (`apply(_:)` before `viewDidLoad`, then hosted in
    /// `UISplitViewController` at 1032x1376): `cardAreaWidth` must not load `view` prematurely, and both `"Pinned"`
    /// and `"Working"` `.list` section headers must materialize visibly aligned with `.grid` headers.
    func testOffWindowApplyThenSplitResizeRendersPinnedAndWorkingSectionHeaders() throws {
        let input = Self.fourSectionDashboardInput(recentCount: 6)
        let sidebar = HomeListViewController(theme: .appDark)
        sidebar.title = "Home"
        sidebar.barItemGroups = makeSplitBarGroups()
        sidebar.apply(input)
        XCTAssertFalse(sidebar.isViewLoaded, "off-window apply(_:) must not trigger viewDidLoad() on sidebar")

        let dashboard = HomeListViewController(theme: .appDark, presentation: .dashboard)
        dashboard.title = "Home"
        dashboard.barItemGroups = makeSplitBarGroups()
        dashboard.apply(input)
        XCTAssertFalse(dashboard.isViewLoaded, "cardAreaWidth must read viewIfLoaded?.bounds.width and never trigger re-entrant viewDidLoad()")
        HomeListViewController.linkSearch(sidebar: sidebar, dashboard: dashboard)

        let sidebarNav = UINavigationController(rootViewController: sidebar)
        sidebarNav.navigationBar.prefersLargeTitles = true
        let dashboardNav = UINavigationController(rootViewController: dashboard)
        dashboardNav.navigationBar.prefersLargeTitles = true

        let split = UISplitViewController(style: .doubleColumn)
        split.preferredSplitBehavior = .tile
        split.preferredDisplayMode = .oneBesideSecondary
        split.presentsWithGesture = false
        split.setViewController(sidebarNav, for: .primary)
        split.setViewController(dashboardNav, for: .secondary)
        split.traitOverrides.userInterfaceIdiom = .pad
        HostRender.host(split, size: CGSize(width: 1032, height: 1376), theme: .dark)
        split.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()

        // Force the exact 1032pt -> 712pt secondary split-resize transition (off-window Mac Catalyst
        // UISplitViewController overlaps secondary at full width 1032pt, so also resize dashboardNav to 712pt).
        dashboardNav.view.frame = CGRect(x: 320, y: 0, width: 712, height: 1376)
        dashboardNav.view.layoutIfNeeded()
        dashboard.view.layoutIfNeeded()
        dashboard.collectionView.layoutIfNeeded()

        XCTAssertEqual(dashboard.snapshot.sections.map(\.id), ["needs-you", "recent", "pinned", "working"])
        XCTAssertEqual(dashboard.currentInput.cardMetrics, HomeCardMetrics(columns: 3, limit: 6),
                       "13-inch iPad portrait split (712pt detail -> 672pt card area) must render 3x2 = 6 cards")

        func headerView(for sectionId: String) throws -> HomeSectionHeaderView {
            let sectionIndex = try XCTUnwrap(dashboard.snapshot.sections.firstIndex { $0.id == sectionId }, "missing section \(sectionId)")
            let path = IndexPath(item: 0, section: sectionIndex)
            let view = dashboard.collectionView.supplementaryView(forElementKind: HomeSectionHeaderView.elementKind, at: path)
            return try XCTUnwrap(view as? HomeSectionHeaderView, "missing materialized HomeSectionHeaderView for \(sectionId)")
        }

        let needsHeader = try headerView(for: "needs-you")
        let needsLabelX = needsHeader.label.convert(needsHeader.label.bounds, to: dashboard.collectionView).minX

        for (sectionId, expectedTitle) in [("pinned", "Pinned"), ("working", "Working")] {
            let sectionIndex = try XCTUnwrap(dashboard.snapshot.sections.firstIndex { $0.id == sectionId })
            let header = try headerView(for: sectionId)
            XCTAssertFalse(header.isHidden, "\(sectionId) header must be visible")
            XCTAssertGreaterThanOrEqual(header.alpha, 0.99, "\(sectionId) header must render at full opacity")
            XCTAssertGreaterThanOrEqual(header.frame.height, 40, "\(sectionId) header height must be >= 40pt, got \(header.frame.height)")
            XCTAssertEqual(header.label.text, expectedTitle)
            XCTAssertFalse(header.label.isHidden)
            XCTAssertGreaterThan(header.label.frame.height, 0, "\(sectionId) header label must have non-zero height")
            let labelX = header.label.convert(header.label.bounds, to: dashboard.collectionView).minX
            XCTAssertEqual(labelX, needsLabelX, accuracy: 1.5, "\(sectionId) header label must align with grid headers")
            let firstCell = try XCTUnwrap(dashboard.collectionView.cellForItem(at: IndexPath(item: 0, section: sectionIndex)))
            XCTAssertLessThanOrEqual(header.frame.maxY, firstCell.frame.minY + 0.5,
                                     "\(sectionId) header must sit cleanly above its first list cell")
        }

        // AX3 on iPad dashboard drops cleanly to 2 cols (712pt portrait split) and 3 cols (1056pt landscape split).
        let axPortrait = self.dashboard(Self.fourSectionDashboardInput(recentCount: 6), width: 712,
                                        category: .accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(axPortrait.currentInput.cardMetrics, HomeCardMetrics(columns: 2, limit: 4))
        let axLandscape = self.dashboard(Self.fourSectionDashboardInput(recentCount: 12), width: 1056,
                                         category: .accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(axLandscape.currentInput.cardMetrics, HomeCardMetrics(columns: 3, limit: 6))
    }

    private static func variedSnapshotProvider(for input: HomeListInput) -> FakeHomeSnapshots {
        var stored: [String: HomeSnapshot] = [:]
        for (index, candidate) in input.recentCandidates.enumerated() {
            let key = HomeSnapshotKey.resolve(serverID: candidate.serverId, targetIdentity: nil, sessionID: candidate.id)
            let snap = HomeSnapshot(data: HomeR2aRenderTests.terminalImage(index), capturedAt: candidate.focusedAt)
            stored[key] = snap
            stored[candidate.id] = snap
        }
        return FakeHomeSnapshots(stored)
    }

    /// #883 (PR 1B): Tier A host renders + AccessibilityAudit across iPad 13" portrait split (3x2 + visible
    /// Pinned/Working headers), iPad 13" landscape split (4x3), iPad 11" portrait split (2x2), and AX3 x Dark & Light.
    func testIPadGridDensityRendersAndAccessibilityAudit() async throws {
        struct RenderCase {
            let name: String
            let size: CGSize
            let recentCount: Int
            let category: UIContentSizeCategory
            let expectedColumns: Int
            let expectedLimit: Int
        }
        let cases: [RenderCase] = [
            RenderCase(name: "ipad13-portrait-split-3x2", size: CGSize(width: 1032, height: 1376),
                       recentCount: 6, category: .large, expectedColumns: 3, expectedLimit: 6),
            RenderCase(name: "ipad13-landscape-split-4x3", size: CGSize(width: 1376, height: 1032),
                       recentCount: 12, category: .large, expectedColumns: 4, expectedLimit: 12),
            RenderCase(name: "ipad11-portrait-split-2x2", size: CGSize(width: 834, height: 1194),
                       recentCount: 6, category: .large, expectedColumns: 2, expectedLimit: 4),
            RenderCase(name: "ipad13-portrait-split-ax3", size: CGSize(width: 1032, height: 1376),
                       recentCount: 6, category: .accessibilityExtraExtraExtraLarge, expectedColumns: 2, expectedLimit: 4),
        ]
        for renderCase in cases {
            for (themeName, theme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                                  ("light", ShinTheme.appLight, HostRender.Theme.light)] {
                let input = Self.fourSectionDashboardInput(recentCount: renderCase.recentCount)
                let provider = Self.variedSnapshotProvider(for: input)
                let sidebar = HomeListViewController(theme: theme)
                sidebar.title = "Home"
                sidebar.presentationOverride = .sidebar
                sidebar.barItemGroups = makeSplitBarGroups()
                sidebar.apply(input)
                let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
                dashboard.title = "Home"
                dashboard.barItemGroups = makeSplitBarGroups()
                dashboard.apply(input)
                HomeListViewController.linkSearch(sidebar: sidebar, dashboard: dashboard)

                let host = SplitChromeRenderHost(sidebar: sidebar, dashboard: dashboard)
                host.traitOverrides.userInterfaceIdiom = .pad
                HostRender.host(host, size: renderCase.size, theme: hostTheme, contentSizeCategory: renderCase.category)
                dashboard.snapshots = provider
                await dashboard.loadSnapshots()
                host.view.layoutIfNeeded()
                sidebar.collectionView.layoutIfNeeded()
                dashboard.collectionView.layoutIfNeeded()

                XCTAssertEqual(dashboard.currentInput.cardMetrics,
                               HomeCardMetrics(columns: renderCase.expectedColumns, limit: renderCase.expectedLimit),
                               "\(renderCase.name)-\(themeName)")

                // Verify AccessibilityAudit on the standalone dashboard at its exact split detail width.
                let detailSize = CGSize(width: renderCase.size.width - host.sidebarWidth, height: renderCase.size.height)
                let auditVC = HomeListViewController(theme: theme, presentation: .dashboard)
                auditVC.title = "Home"
                auditVC.apply(input)
                auditVC.snapshots = provider
                HostRender.host(auditVC, size: detailSize, theme: hostTheme, contentSizeCategory: renderCase.category)
                await auditVC.loadSnapshots()
                auditVC.collectionView.layoutIfNeeded()
                let report = AccessibilityAudit.run(
                    auditVC, screen: "\(renderCase.name)-\(themeName)",
                    size: detailSize, theme: hostTheme, category: renderCase.category)
                XCTAssertTrue(report.isClean, report.detail())

                let png = try HostRender.png(
                    of: host, size: renderCase.size, theme: hostTheme, contentSizeCategory: renderCase.category)
                XCTAssertGreaterThan(png.count, 5000, "\(renderCase.name)-\(themeName)")
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(png, name: "\(renderCase.name)-\(themeName)", to: directory)
                }
            }
        }
    }
    /// iOS 27 `UISplitViewController` gives the secondary column full screen width with `safeAreaInsets.left`
    /// under the sidebar: `collectionView` must pin horizontally to `view.safeAreaLayoutGuide` so dashboard
    /// cards use the visible pane width (3×2 on 13" portrait) and `.list` headers never hide behind the sidebar.
    func testCollectionViewPinsHorizontallyToSafeAreaGuideForIOS27SplitOverlay() {
        let vc = HomeListViewController(theme: .appDark, input: .loading, presentation: .dashboard)
        vc.loadViewIfNeeded()
        let guide = vc.view.safeAreaLayoutGuide
        let list = vc.collectionView
        func pinned(_ attr: NSLayoutConstraint.Attribute) -> Bool {
            vc.view.constraints.contains { c in
                let a = (c.firstItem === list && c.firstAttribute == attr && c.secondItem === guide && c.secondAttribute == attr)
                let b = (c.secondItem === list && c.secondAttribute == attr && c.firstItem === guide && c.firstAttribute == attr)
                return a || b
            }
        }
        XCTAssertTrue(pinned(.leading), "collectionView leading must pin to view.safeAreaLayoutGuide")
        XCTAssertTrue(pinned(.trailing), "collectionView trailing must pin to view.safeAreaLayoutGuide")
    }
}
#endif
