import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// TF238 (#829): Continue Working could expand but never collapse. The control is a full-width "Show less"
/// beside "Show all", and the list owns the expanded flag so a re-render cannot silently re-expand or drop it.
@MainActor
final class HomeContinueWorkingCollapseTests: XCTestCase {
    private func phone(_ input: HomeListInput = R2aFixture.input()) -> HomeListViewController {
        let vc = HomeListViewController(theme: .appDark)
        vc.apply(input)
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 852), theme: .dark)
        vc.collectionView.layoutIfNeeded()
        return vc
    }

    private func cardIds(_ vc: HomeListViewController) -> [String] {
        vc.snapshot.allItems.filter { $0.kind == .sessionCard }.compactMap { $0.card?.sessionId }
    }

    private func select(_ itemId: String, in vc: HomeListViewController) throws {
        let sectionIndex = try XCTUnwrap(vc.snapshot.sections.firstIndex { section in
            section.items.contains { $0.id == itemId }
        }, "no section holds \(itemId)")
        let itemIndex = try XCTUnwrap(vc.snapshot.sections[sectionIndex].items.firstIndex { $0.id == itemId })
        vc.selectItem(atSection: sectionIndex, item: itemIndex)
    }

    /// The expanded grid is capped, offers `Show less`, and selecting it collapses back to the card limit.
    func testExpandedContinueWorkingOffersShowLessWhichCollapses() throws {
        let vc = phone()
        XCTAssertEqual(cardIds(vc).count, 4, "the phone caps Continue Working at four cards")
        try select("continue-show-all", in: vc)
        XCTAssertEqual(cardIds(vc).count, 6, "Show all reveals every session")

        let showLess = try XCTUnwrap(vc.snapshot.allItems.first { $0.id == "continue-show-less" },
                                    "expanded Continue Working must offer Show less")
        XCTAssertEqual(showLess.title, "Show less")

        try select("continue-show-less", in: vc)
        XCTAssertEqual(cardIds(vc).count, 4, "Show less collapses to the limit")
    }

    /// The collapse row reads as collapsing: `Show less` shows an up chevron, not the forward one.
    func testShowLessUsesAnUpChevron() throws {
        let vc = phone()
        try select("continue-show-all", in: vc)
        let path = try XCTUnwrap(vc.indexPath(ofItemId: "continue-show-less"))
        vc.collectionView.scrollToItem(at: path, at: .bottom, animated: false)
        vc.collectionView.layoutIfNeeded()
        let cell = try XCTUnwrap(vc.collectionView.cellForItem(at: path) as? HomeSessionCardCell)
        XCTAssertEqual(cell.chevronSymbolName, "chevron.up", "Show less points up")
    }

    /// The list owns Continue Working expansion: a fresh app render keeps it expanded, and a collapse survives
    /// the next render (a poll re-applies the same input every five seconds).
    func testContinueWorkingExpansionIsOwnedByTheListAcrossRenders() throws {
        let vc = phone()
        try select("continue-show-all", in: vc)
        XCTAssertEqual(cardIds(vc).count, 6)

        vc.apply(R2aFixture.input())
        XCTAssertEqual(cardIds(vc).count, 6, "a re-render must not collapse the person's expansion")

        try select("continue-show-less", in: vc)
        XCTAssertEqual(cardIds(vc).count, 4)

        vc.apply(R2aFixture.input())
        XCTAssertEqual(cardIds(vc).count, 4, "a re-render must not re-expand after a collapse")
    }

    /// Root cause guard: the list owns the flag, so a render that still carries the old expanded seed (the app
    /// never sets it) cannot re-expand after the person tapped Show less.
    func testAStaleExpandedSeedDoesNotUndoACollapse() throws {
        let vc = phone()
        try select("continue-show-all", in: vc)
        XCTAssertTrue(vc.currentInput.continueExpanded)
        try select("continue-show-less", in: vc)
        XCTAssertFalse(vc.currentInput.continueExpanded)

        var stale = R2aFixture.input()
        stale.continueExpanded = true
        vc.apply(stale)
        XCTAssertFalse(vc.currentInput.continueExpanded, "a stale expanded seed must not undo a collapse")
    }
}
#endif
