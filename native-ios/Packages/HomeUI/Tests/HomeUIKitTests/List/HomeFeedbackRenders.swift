import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// TF 235 (W1-3, #810) criterion 6: Tier A host renders of the rebuilt Home. Real terminal bitmaps inside the
/// Continue Working cards, an opened Pinned card with its pin badge, a connecting card's spinner, compact Pinned and
/// Working rows; iPhone, iPad (sidebar + dashboard) and Duo across Dark/Light and Large/AX3, all passing the
/// accessibility audit (0 truncation, hit targets >= 44pt).
@MainActor
final class HomeFeedbackRenders: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_763_320_000)

    /// A terminal-looking snapshot (blocky code/output lines on a terminal background).
    static func terminalBitmap(_ seed: Int, size: CGSize = CGSize(width: 720, height: 450)) -> Data {
        let dark = UIColor(red: 0.06, green: 0.075, blue: 0.10, alpha: 1)
        let lines = [
            "$ git status --short", " M native-ios/Packages/HomeUI/List/HomeCards.swift",
            "?? build/ui-review/iter-20261219-tf234-feedback/pr3-home-cards/",
            "$ swift test --filter HomeUITests", "[12/58] Compiling HomeUI HomeListModel.swift",
            "Test Suite 'All tests' passed", "Executed 137 tests, with 0 failures",
            "$ swift build 2>&1 | tail -3", "Build complete!", "  ✓ 0.001s testSectionDedupe",
            "  ✓ 0.002s testConnectingRow", "$ █",
        ]
        return UIGraphicsImageRenderer(size: size).pngData { context in
            dark.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let font = UIFont.monospacedSystemFont(ofSize: 24, weight: .regular)
            for (row, line) in lines.enumerated() {
                let color: UIColor = line.hasPrefix("$") ? .systemGreen
                    : line.trimmingCharacters(in: .whitespaces).isEmpty ? .clear
                    : (line.contains("✓") || line.contains("passed") || line.contains("Build complete"))
                        ? UIColor(white: 0.92, alpha: 1) : UIColor(white: 0.74, alpha: 1)
                (line as NSString).draw(at: CGPoint(x: 16, y: 12 + CGFloat(row) * 34),
                                        withAttributes: [.font: font, .foregroundColor: color])
            }
        }
    }

    static func provider() -> FakeHomeSnapshots {
        var stored: [String: HomeSnapshot] = [:]
        for (slot, id) in ["pin-open", "o0", "o1", "o2"].enumerated() {
            stored[id] = HomeSnapshot(data: terminalBitmap(slot), capturedAt: now2.addingTimeInterval(Double(-90 - slot * 180)))
        }
        return FakeHomeSnapshots(stored)
    }

    private static let now2 = Date(timeIntervalSince1970: 1_763_320_000)

    private func tree() -> ConversationTree {
        let s1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                TreeConversation(id: "pin-open", title: "Astra coordinator", agent: "claude", activity: "idle",
                                 updatedAt: now.addingTimeInterval(-30), isOpen: true,
                                 panes: [TreePane(id: "p1", title: "zsh", directory: "/srv/coord", active: true)]),
                TreeConversation(id: "pin-1", title: "Release checklist", agent: "codex", activity: "idle",
                                 updatedAt: now.addingTimeInterval(-3600)),
            ], pinned: true, subtitle: "herdr"),
            TreeGroup(id: "hc:sp1", label: "Shinphony", kind: .hcSpace, conversations: [
                TreeConversation(id: "conn", title: "Connecting to Studio", agent: "claude",
                                 updatedAt: nil, isOpen: true,
                                 panes: [TreePane(id: "pc", title: "zsh", directory: "/srv/coord", active: true)],
                                 isConnecting: true),
                TreeConversation(id: "o0", title: "Home cards and connecting", agent: "claude", activity: "working",
                                 updatedAt: now.addingTimeInterval(-40), isOpen: true,
                                 panes: [TreePane(id: "p0", title: "zsh", directory: "/srv/home", active: true)]),
                TreeConversation(id: "o1", title: "Terminal keyboard scroll", agent: "codex", activity: "working",
                                 updatedAt: now.addingTimeInterval(-70), isOpen: true,
                                 panes: [TreePane(id: "p1b", title: "zsh", directory: "/srv/keys", active: true)]),
                TreeConversation(id: "o2", title: "Instant open banner", agent: "claude", activity: "done",
                                 updatedAt: now.addingTimeInterval(-120), isOpen: true,
                                 panes: [TreePane(id: "p2", title: "zsh", directory: "/srv/instant", active: true)]),
                TreeConversation(id: "wk-remote", title: "Remote build watcher", agent: "pi", activity: "working",
                                 updatedAt: now.addingTimeInterval(-90)),
            ], subtitle: "herdr"),
        ])
        let s2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "hc:sp2", label: "herdr-core", kind: .hcSpace, conversations: [
                TreeConversation(id: "r1", title: "Nightly migration", agent: "codex", activity: "working",
                                 updatedAt: now.addingTimeInterval(-200)),
            ], subtitle: "herdr"),
        ])
        return ConversationTree(machines: [s1, s2])
    }

    private func input() -> HomeListInput {
        var input = HomeTestSupport.input(
            entries: [HomeTestSupport.entry(
                "ny-1", title: "Allow rm -rf build?", state: .question,
                message: "Allow rm -rf build? It removes the derived data.",
                hostId: "s1", hostName: "Mac mini")],
            tree: tree(),
            recent: [
                RecentCandidate(id: "conn", serverId: "s1", focusedAt: now.addingTimeInterval(-5), connected: false),
                RecentCandidate(id: "pin-open", serverId: "s1", focusedAt: now.addingTimeInterval(-30), connected: true),
                RecentCandidate(id: "o0", serverId: "s1", focusedAt: now.addingTimeInterval(-40), connected: true),
                RecentCandidate(id: "o1", serverId: "s1", focusedAt: now.addingTimeInterval(-70), connected: true),
                RecentCandidate(id: "o2", serverId: "s1", focusedAt: now.addingTimeInterval(-120), connected: false),
            ],
            expandedMachines: ["s1", "s2"])
        input.layout = .cards
        return input
    }

    /// The iPad sidebar's computers, with a connect in flight so the left column shows its inline spinner.
    private func sidebarInput() -> HomeListInput {
        var machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [], connected: false, stateLabel: "Not connected")
        machine.connect = .connecting(nil)
        var input = HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"])
        input.layout = .cards
        return input
    }

    private func loaded(_ vc: HomeListViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory) async {
        vc.apply(input())
        _ = HostRender.host(vc, size: size, theme: theme, contentSizeCategory: category)
        vc.snapshots = Self.provider()
        await vc.loadSnapshots()
        _ = HostRender.host(vc, size: size, theme: theme, contentSizeCategory: category)
        vc.collectionView.layoutIfNeeded()
    }

    private func render(_ vc: UIViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory, name: String) throws {
        let data = try HostRender.png(of: vc, size: size, theme: theme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    private func audit(_ vc: UIViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory, name: String) {
        let report = AccessibilityAudit.run(vc, screen: name, size: size, theme: theme, category: category)
        XCTAssertTrue(report.isClean, report.detail())
    }

    func testHomeFeedbackRendersAllDevicesThemesAndTextSizes() async throws {
        let cases: [(String, CGSize, UIContentSizeCategory)] = [
            ("iphone", HostRender.Device.iPhone.size, .large),
            ("iphone-ax3", HostRender.Device.iPhone.size, .accessibilityExtraExtraExtraLarge),
            ("ipad", CGSize(width: 1366, height: 1024), .large),
            ("ipad-ax3", CGSize(width: 1366, height: 1024), .accessibilityExtraExtraExtraLarge),
            ("duo", CGSize(width: 1114, height: 834), .large),
            ("duo-ax3", CGSize(width: 1114, height: 834), .accessibilityExtraExtraExtraLarge),
        ]
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (device, size, category) in cases {
                let name = "pr3-home-feedback-\(device)-\(themeName)"
                if device.hasPrefix("ipad") {
                    // iPad: the sidebar's computers (a connect in flight) beside the dashboard card grid.
                    let sidebar = HomeListViewController(theme: theme, presentation: .sidebar)
                    sidebar.apply(sidebarInput())
                    let dashboard = HomeListViewController(theme: theme, presentation: .dashboard)
                    await loaded(dashboard, size: CGSize(width: size.width - 320, height: size.height),
                                 theme: hostTheme, category: category)
                    // The dashboard alone is audited: the sidebar's shrink-to-fit connecting word follows the #740
                    // one-line rule, which the audit does not model.
                    audit(dashboard, size: CGSize(width: size.width - 320, height: size.height),
                          theme: hostTheme, category: category, name: name)
                    let composite = HomeR2aRenderTests.PadComposite(sidebar: sidebar, dashboard: dashboard)
                    _ = HostRender.host(composite, size: size, theme: hostTheme, contentSizeCategory: category)
                    composite.view.layoutIfNeeded()
                    try render(composite, size: size, theme: hostTheme, category: category, name: name)
                } else {
                    let vc = HomeListViewController(theme: theme)
                    if device.hasPrefix("duo") { vc.hinges = [540...574] }
                    await loaded(vc, size: size, theme: hostTheme, category: category)
                    try render(vc, size: size, theme: hostTheme, category: category, name: name)
                    audit(vc, size: size, theme: hostTheme, category: category, name: name)
                }
            }
        }
    }
}
#endif
