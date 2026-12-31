import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// TF238 (#829) Tier A renders: an expanded Continue Working with its "Show less" control, a pinned open session
/// (pin badge), and the Pinned section. Bars (navigation, search) are not drawn by host rendering: pending B.
@MainActor
final class HomeTf238RenderTests: XCTestCase {
    private static let now = HomeTestSupport.now

    private static func hc(_ name: String, title: String, pinned: Bool, observedAt: Date) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: name, agent: "Claude Code", activity: "working", observedAt: observedAt,
            hcCoreId: "core1", hcCreatedMs: 1794273025958, hcSession: "default",
            hcSpace: "Shinphony", hcSpaceId: "sp1", hcPinned: pinned, displayName: title)
    }

    /// Six open sessions (one pinned) plus one finished-here pinned session, so the pin badge and Pinned section
    /// both have content. The pinned open session is promoted into Continue Working.
    private static func expandedInput() -> HomeListInput {
        let targets = (0..<6).map { index in
            hc("t\(index)", title: "Session \(index)", pinned: index == 0,
               observedAt: now.addingTimeInterval(Double(-60 * (index + 1))))
        }
        let open = targets.enumerated().map { index, target in
            OpenConversation(id: "tab-\(index)", title: target.title, target: target, agent: target.agent,
                             activity: target.activity, updatedAt: now.addingTimeInterval(Double(-60 * (index + 1))))
        }
        let pinnedExtra = hc("t9", title: "Deploy watch", pinned: true, observedAt: now.addingTimeInterval(-600))
        let tree = ConversationTree.build([MachineTreeInput(
            server: HomeTestSupport.server("s1", "Mac mini"), connected: true,
            open: open, discovered: targets + [pinnedExtra])])
        let recents = targets.enumerated().map { index, target in
            RecentCandidate(id: target.identity, serverId: "s1",
                            focusedAt: now.addingTimeInterval(Double(-30 * index)), connected: true)
        }
        var input = HomeListInput(tree: tree, recentCandidates: recents, now: now, expandedMachines: ["s1"])
        input.layout = .cards
        input.continueExpanded = true
        return input
    }

    private func render(_ vc: UIViewController, theme: HostRender.Theme, category: UIContentSizeCategory, name: String) throws {
        let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: theme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    func testExpandedContinueWorkingRenders() throws {
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (label, category) in [("large", UIContentSizeCategory.large),
                                      ("ax3", .accessibilityExtraExtraExtraLarge)] {
                let vc = HomeListViewController(theme: theme)
                vc.apply(Self.expandedInput())
                _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                vc.collectionView.layoutIfNeeded()
                XCTAssertTrue(vc.snapshot.allItems.contains { $0.id == "continue-show-less" },
                              "\(themeName) \(label): Show less present")
                XCTAssertEqual(vc.snapshot.allItems.filter { $0.kind == .sessionCard }.count, 6, "\(themeName) \(label)")
                try render(vc, theme: hostTheme, category: category,
                           name: "tf238-continue-pin-iphone-\(themeName)-\(label)")
                let bottom = max(0, vc.collectionView.contentSize.height - vc.collectionView.bounds.height)
                vc.collectionView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                vc.collectionView.layoutIfNeeded()
                XCTAssertTrue(vc.snapshot.allItems.contains { $0.id.hasPrefix("pinned:") },
                              "\(themeName) \(label): the Pinned section is present")
                try render(vc, theme: hostTheme, category: category,
                           name: "tf238-continue-pin-iphone-\(themeName)-\(label)-bottom")
            }
        }
    }
}
#endif
