import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// TF239 (#832) Tier A renders: Continue Working with the open Pinned cards carrying their `pin.fill` badge, and an
/// authoritative `Pinned` section that lists **all** live Pinned sessions (opened and un-opened) across two
/// computers. Bars (navigation, search) are not drawn by host rendering: pending B.
@MainActor
final class HomeTf239RenderTests: XCTestCase {
    private static let now = HomeTestSupport.now

    private static func pinned(_ id: String, _ title: String, _ index: Int, isOpen: Bool) -> TreeConversation {
        HomeTestSupport.treeConversation(
            id, title: title, activity: "idle", isOpen: isOpen,
            updatedAt: now.addingTimeInterval(Double(-30 * index)))
    }

    /// Eight Pinned sessions across two computers (p1…p7 open, p8 un-opened); p1…p7 are recent candidates, so the
    /// phone shows four cards plus `Show all` while `Pinned` lists all eight.
    private static func input() -> HomeListInput {
        let s1 = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                pinned("p1", "Release notes polish", 1, isOpen: true),
                pinned("p2", "Astra coordinator", 2, isOpen: true),
                pinned("p3", "Migration check", 3, isOpen: true),
                pinned("p4", "W1-Home task", 4, isOpen: true),
            ], pinned: true, subtitle: "herdr"),
        ])
        let s2 = HomeTestSupport.treeMachine("s2", "Studio", groups: [
            TreeGroup(id: "pinned", label: "Pinned", kind: .pinned, conversations: [
                pinned("p5", "Docs cleanup", 5, isOpen: true),
                pinned("p6", "Deploy watch", 6, isOpen: true),
                pinned("p7", "Nightly sweep", 7, isOpen: true),
                pinned("p8", "Old Pinned tab", 8, isOpen: false),
            ], pinned: true, subtitle: "herdr"),
        ])
        let recents = (1...7).map { index in
            RecentCandidate(id: "p\(index)", serverId: index <= 4 ? "s1" : "s2",
                            focusedAt: now.addingTimeInterval(Double(-30 * index)), connected: true)
        }
        return HomeTestSupport.input(
            tree: ConversationTree(machines: [s1, s2]), recent: recents,
            expandedMachines: ["s1", "s2"], layout: .cards)
    }

    private func render(_ vc: UIViewController, theme: HostRender.Theme, category: UIContentSizeCategory, name: String) throws {
        let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: theme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    func testPinnedCompleteRenders() throws {
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (label, category) in [("large", UIContentSizeCategory.large),
                                      ("ax3", .accessibilityExtraExtraExtraLarge)] {
                let vc = HomeListViewController(theme: theme)
                vc.apply(Self.input())
                _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                vc.collectionView.layoutIfNeeded()

                let cards = vc.snapshot.allItems.filter { $0.kind == .sessionCard }
                // Accessibility sizes use one column of two cards; standard sizes show four.
                XCTAssertEqual(cards.count, label == "ax3" ? 2 : 4, "\(themeName) \(label): visible cards")
                XCTAssertTrue(cards.allSatisfy { $0.card?.isPinned == true },
                              "\(themeName) \(label): every visible card carries the pin badge")
                XCTAssertTrue(vc.snapshot.allItems.contains { $0.id == "continue-show-all" }, "\(themeName) \(label)")

                let pinnedRows = vc.snapshot.sections.first { $0.id == "pinned" }?.items ?? []
                XCTAssertEqual(pinnedRows.count, 8, "\(themeName) \(label): Pinned lists all eight sessions")
                try render(vc, theme: hostTheme, category: category,
                           name: "tf239-pinned-complete-iphone-\(themeName)-\(label)")

                let bottom = max(0, vc.collectionView.contentSize.height - vc.collectionView.bounds.height)
                vc.collectionView.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                vc.collectionView.layoutIfNeeded()
                try render(vc, theme: hostTheme, category: category,
                           name: "tf239-pinned-complete-iphone-\(themeName)-\(label)-bottom")
            }
        }
    }
}
#endif
