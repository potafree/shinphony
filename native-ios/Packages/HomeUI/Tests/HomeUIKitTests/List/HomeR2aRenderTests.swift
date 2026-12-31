import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// R2a renders (#670 criterion 5). Fixture: two computers (one offline), one Needs You, six open sessions of which
/// four have snapshots. Bars (UINavigationBar, large title, search) are not drawn by host rendering: pending B.
@MainActor
final class HomeR2aRenderTests: XCTestCase {
    static let palettes: [UIColor] = [
        UIColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1), UIColor(red: 0.98, green: 0.98, blue: 0.97, alpha: 1),
        UIColor(red: 0.05, green: 0.11, blue: 0.16, alpha: 1), UIColor(red: 0.16, green: 0.16, blue: 0.16, alpha: 1),
    ]

    /// A terminal-looking snapshot: monospaced lines on a terminal background.
    static func terminalImage(_ index: Int) -> Data {
        let size = CGSize(width: 640, height: 400)
        let background = palettes[index % palettes.count]
        let dark = index % palettes.count != 1
        let lines = [
            "$ swift test --filter HomeUITests", "Building for debugging...", "[42/58] Compiling HomeUI HomeCards.swift",
            "Test Suite 'All tests' started", "  ✓ testDashboardColumns (0.001s)", "  ✓ testCardsCapAtFour (0.002s)",
            "Executed 113 tests, with 0 failures", "$ git status", "On branch r2a-home", "nothing to commit, working tree clean", "$ ▌",
        ]
        return UIGraphicsImageRenderer(size: size).pngData { context in
            background.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let font = UIFont.monospacedSystemFont(ofSize: 22, weight: .regular)
            for (row, line) in lines.enumerated() {
                let color: UIColor = line.hasPrefix("$") ? (dark ? .systemGreen : .systemBlue)
                    : line.contains("✓") ? (dark ? UIColor(white: 0.85, alpha: 1) : .darkGray)
                    : (dark ? UIColor(white: 0.75, alpha: 1) : UIColor(white: 0.25, alpha: 1))
                (line as NSString).draw(at: CGPoint(x: 18, y: 14 + CGFloat(row) * 34), withAttributes: [.font: font, .foregroundColor: color])
            }
        }
    }

    static func provider() -> FakeHomeSnapshots {
        var stored: [String: HomeSnapshot] = [:]
        for (slot, id) in ["o0", "o1", "o2", "o3"].enumerated() {
            stored[id] = HomeSnapshot(data: terminalImage(slot), capturedAt: R2aFixture.now.addingTimeInterval(Double(-90 - slot * 240)))
        }
        return FakeHomeSnapshots(stored)
    }

    /// Two computers (Mac mini connected with six sessions, devbox offline), one question.
    static func input(layout: HomeLayout) -> HomeListInput {
        var input = R2aFixture.input(layout: layout)
        input.entries = [HomeTestSupport.entry(
            "n1", title: "Release notes for 1.3", state: .question, message: "Ship the changelog as written, or trim the beta notes first?",
            since: R2aFixture.now.addingTimeInterval(-240), hostId: "s1", hostName: "Mac mini")]
        return input
    }

    private func render(_ vc: UIViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory, name: String) throws {
        let data = try HostRender.png(of: vc, size: size, theme: theme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    private func loaded(_ vc: HomeListViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory) async {
        HostRender.host(vc, size: size, theme: theme, contentSizeCategory: category)
        vc.snapshots = Self.provider()
        await vc.loadSnapshots()
    }

    func testPhoneRenders() async throws {
        for (themeName, theme, hostTheme) in [("light", ShinTheme.appLight, HostRender.Theme.light), ("dark", .appDark, .dark)] {
            for layout in HomeLayout.allCases {
                for (label, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    let vc = HomeListViewController(theme: theme)
                    vc.apply(Self.input(layout: layout))
                    await loaded(vc, size: HostRender.Device.iPhone.size, theme: hostTheme, category: category)
                    if layout == .cards, category == .large {
                        XCTAssertEqual(vc.visibleCardCells().filter { !$0.thumbnailView.isHidden }.count, 4, "\(themeName)")
                    }
                    try render(vc, size: HostRender.Device.iPhone.size, theme: hostTheme, category: category,
                               name: "r2a-home-iphone-\(layout.rawValue)-\(themeName)-\(label)")
                    // The rest of the page below the first screen (Computers).
                    if label == "default" {
                        vc.collectionView.layoutIfNeeded()
                        let bottom = max(0, vc.collectionView.contentSize.height - vc.collectionView.bounds.height)
                        vc.collectionView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                        try render(vc, size: HostRender.Device.iPhone.size, theme: hostTheme, category: category,
                                   name: "r2a-home-iphone-\(layout.rawValue)-\(themeName)-\(label)-scrolled")
                    }
                }
            }
        }
    }

    /// The iPad split as the shell lays it out: sidebar (Computers) beside the dashboard; collapsed = dashboard alone.
    final class PadComposite: UIViewController {
        let sidebar: HomeListViewController?
        let dashboard: HomeListViewController
        let sidebarWidth: CGFloat = 320

        init(sidebar: HomeListViewController?, dashboard: HomeListViewController) {
            self.sidebar = sidebar
            self.dashboard = dashboard
            super.init(nibName: nil, bundle: nil)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            for child in [sidebar, dashboard].compactMap({ $0 }) {
                addChild(child)
                view.addSubview(child.view)
                child.didMove(toParent: self)
            }
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            let leading = sidebar == nil ? 0 : sidebarWidth
            sidebar?.view.frame = CGRect(x: 0, y: 0, width: sidebarWidth, height: view.bounds.height)
            dashboard.view.frame = CGRect(x: leading, y: 0, width: view.bounds.width - leading, height: view.bounds.height)
        }
    }

    func testPadDashboardRenders() async throws {
        let sizes: [(String, CGSize)] = [("1366x1024", CGSize(width: 1366, height: 1024)), ("834x1194", CGSize(width: 834, height: 1194))]
        for (themeName, theme, hostTheme) in [("light", ShinTheme.appLight, HostRender.Theme.light), ("dark", .appDark, .dark)] {
            for (sizeName, size) in sizes {
                for sidebarShown in [true, false] {
                    let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
                    dashboard.apply(Self.input(layout: .cards))
                    var sidebar: HomeListViewController?
                    if sidebarShown {
                        let side = HomeListViewController(theme: theme)
                        side.presentationOverride = .sidebar
                        side.apply(Self.input(layout: .cards))
                        sidebar = side
                    }
                    let composite = PadComposite(sidebar: sidebar, dashboard: dashboard)
                    HostRender.host(composite, size: size, theme: hostTheme)
                    dashboard.snapshots = Self.provider()
                    await dashboard.loadSnapshots()
                    composite.view.layoutIfNeeded()
                    XCTAssertEqual(dashboard.currentInput.cardMetrics.columns,
                                   homeDashboardColumns(width: dashboard.view.bounds.width - 40), sizeName)
                    try render(composite, size: size, theme: hostTheme, category: .large,
                               name: "r2a-home-ipad-\(sizeName)-\(sidebarShown ? "sidebar" : "collapsed")-\(themeName)")
                }
            }
        }
    }

    func testPadDashboardWithNothingOpenRenders() async throws {
        for (themeName, theme, hostTheme) in [("light", ShinTheme.appLight, HostRender.Theme.light), ("dark", .appDark, .dark)] {
            var input = R2aFixture.input(layout: .cards, recents: 0, sessionCount: 0, entries: [])
            input.entries = [HomeTestSupport.entry(
                "n1", title: "Release notes for 1.3", state: .question, message: "Ship the changelog as written, or trim the beta notes first?",
                since: R2aFixture.now.addingTimeInterval(-240), hostId: "s1", hostName: "Mac mini")]
            let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
            dashboard.apply(input)
            let side = HomeListViewController(theme: theme)
            side.presentationOverride = .sidebar
            side.apply(input)
            let composite = PadComposite(sidebar: side, dashboard: dashboard)
            HostRender.host(composite, size: CGSize(width: 1366, height: 1024), theme: hostTheme)
            XCTAssertNotNil(dashboard.indexPath(ofItemId: "start:s1"))
            try render(composite, size: CGSize(width: 1366, height: 1024), theme: hostTheme, category: .large,
                       name: "r2a-home-ipad-1366x1024-nothing-open-\(themeName)")
        }
    }
}
#endif
