#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// 1.3.1 Atlas audit (`iter-20261221-131/ui-atlas-131-carbon-review.md`) P0-2 (Herdr helpers on Duo) and P0-3
/// (hc history under the floating Back to Live pill and inside Duo's right system rail).
@MainActor
final class Atlas131HelpersAndHistoryUIKitTests: XCTestCase {
    private typealias F = HerdrHelpersFixtures
    private var retained: [UIViewController] = []
    /// Duo folded, one screen: 466 x 678 with the system status rail on the right (`safeAreaInsets.right` ~ 68).
    private static let duoSize = CGSize(width: 466, height: 678)
    private static let duoRail = UIEdgeInsets(top: 0, left: 0, bottom: 20, right: 68)
    /// The `.large` sheet on Duo: the screen less the status bar and the sheet's top gap.
    private static let duoLargeSheet = CGSize(width: 466, height: 678 - 56)

    private func host(_ controller: UIViewController, size: CGSize, category: UIContentSizeCategory = .large) {
        HostRender.host(controller, size: size, theme: .dark, contentSizeCategory: category)
        PageFixtures.settle(controller.view)
        retained.append(controller)
    }


    /// The Atlas Duo capture: the uncompressed "Open Terminal to Respond" + ⋯ need a few points more than the bar
    /// has. Measure them here (host fonts differ from the simulator) and give the bar 12 pt less than that.
    func testP0_2_ActionBarStaysHorizontalWithIconOnlyMoreAtDuoWidth() throws {
        let probe = F.controller()
        host(probe, size: CGSize(width: 600, height: 800))
        let natural = try XCTUnwrap(probe.actionBar.primaryButton).intrinsicContentSize.width
            + CGFloat(ShinSpacing.sm) + (try XCTUnwrap(probe.actionBar.moreButton)).intrinsicContentSize.width
        let margins = 2 * CGFloat(ShinSpacing.lg)
        let width = (natural - 12 + margins + Self.duoRail.right).rounded()
        let sheet = F.controller()
        ForcedSafeArea.apply(Self.duoRail, to: sheet)
        host(sheet, size: CGSize(width: width, height: Self.duoLargeSheet.height))
        XCTAssertLessThan(sheet.actionBar.bounds.width, natural, "the case under test: the natural row does not fit")
        let bar = sheet.actionBar
        let more = try XCTUnwrap(bar.moreButton, "blocked helper has a ⋯ menu")
        XCTAssertEqual(bar.visibleActions.count, 1, "one primary + ⋯ (fixture shape)")
        XCTAssertEqual(bar.axis, .horizontal, "Duo: \"Open Terminal to Respond\" + ⋯ stay on one row")
        XCTAssertGreaterThanOrEqual(more.bounds.width, 44)
        XCTAssertLessThanOrEqual(more.bounds.width, 72, "⋯ stays icon sized, not a full-width bar")
        XCTAssertLessThanOrEqual(bar.bounds.height, 72, "one row of actions, not two")
        let primary = try XCTUnwrap(bar.primaryButton)
        XCTAssertLessThanOrEqual(primary.frame.maxX, more.frame.minX + 0.5)
        let label = try XCTUnwrap(primary.titleLabel)
        let need = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
        XCTAssertGreaterThanOrEqual(label.bounds.height, need - 1, "primary title is not clipped")
        let barFrame = bar.convert(bar.bounds, to: sheet.view)
        XCTAssertLessThanOrEqual(barFrame.maxX, sheet.view.safeAreaLayoutGuide.layoutFrame.maxX + 0.5)
    }

    func testP0_2_AccessibilitySizesStackButKeepMoreCompact() throws {
        let sheet = F.controller()
        host(sheet, size: CGSize(width: 393, height: 852), category: .accessibilityExtraLarge)
        let bar = sheet.actionBar
        XCTAssertEqual(bar.axis, .vertical, "AX3 stacks the actions")
        let more = try XCTUnwrap(bar.moreButton)
        XCTAssertLessThan(more.bounds.width, bar.bounds.width / 2, "⋯ is not a full-width blank bar at AX3")
        XCTAssertGreaterThanOrEqual(more.bounds.width, 44)
        let primary = try XCTUnwrap(bar.primaryButton)
        XCTAssertEqual(primary.bounds.width, bar.bounds.width, accuracy: 0.5, "the primary action still fills the row")
    }

    func testP0_2_CompactHeightScreensOpenTheHelpersSheetAtLarge() throws {
        let duo = try PageFixtures.page(theme: .appDark, session: F.session(manager: .hc), tools: HelpersBarTools())
        host(duo, size: Self.duoSize)
        let duoSheet = F.controller()
        duo.configureHelpersPresentation(duoSheet, folds: [])
        XCTAssertEqual(duoSheet.modalPresentationStyle, .pageSheet)
        let sheet = try XCTUnwrap(duoSheet.sheetPresentationController)
        XCTAssertEqual(sheet.detents.map(\.identifier), [.medium, .large])
        XCTAssertEqual(sheet.selectedDetentIdentifier, .large, "Duo (678 pt) opens at .large, not .medium")

        let phone = try PageFixtures.page(theme: .appDark, session: F.session(manager: .hc), tools: HelpersBarTools())
        host(phone, size: CGSize(width: 393, height: 852))
        let phoneSheet = F.controller()
        phone.configureHelpersPresentation(phoneSheet, folds: [])
        let phoneSelected = try XCTUnwrap(phoneSheet.sheetPresentationController).selectedDetentIdentifier
        XCTAssertTrue(phoneSelected == nil || phoneSelected == .medium, "tall phones keep the .medium peek")
    }

    func testP0_2_DuoLargeSheetShowsWholeHeaderCardAndTranscriptOnOpen() throws {
        let sheet = F.controller()
        ForcedSafeArea.apply(Self.duoRail, to: sheet)
        host(sheet, size: Self.duoLargeSheet)
        let scroll = sheet.scrollView
        XCTAssertEqual(scroll.contentOffset.y, -scroll.adjustedContentInset.top, accuracy: 0.5, "opens at the top")
        let visible = scroll.convert(scroll.bounds, to: sheet.view)
        let header = sheet.headerCard.convert(sheet.headerCard.bounds, to: sheet.view)
        XCTAssertGreaterThanOrEqual(header.minY, visible.minY - 0.5)
        XCTAssertLessThanOrEqual(header.maxY, visible.maxY + 0.5, "header card \(header) sliced by \(visible)")
        let transcript = sheet.transcriptCard.convert(sheet.transcriptCard.bounds, to: sheet.view)
        let shown = transcript.intersection(visible)
        XCTAssertFalse(shown.isNull)
        XCTAssertGreaterThanOrEqual(shown.height, 140, "transcript visible on open: \(shown.height) pt")
    }


    private func historyText(rows: Int = 200) -> String {
        (0 ..< rows).map { "Test Case 'Suite.test\($0)' passed (0.01 seconds)" }.joined(separator: "\n")
            + "\n$ swift test --filter Suite8"
    }

    private func lastLineRect(_ controller: HcHistoryViewController) -> CGRect {
        let textView = controller.textView
        let manager = textView.layoutManager
        manager.ensureLayout(for: textView.textContainer)
        let glyph = max(0, manager.numberOfGlyphs - 1)
        var rect = manager.lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
        rect.origin.x += textView.textContainerInset.left
        rect.origin.y += textView.textContainerInset.top
        return textView.convert(rect, to: controller.view)
    }

    func testP0_3_BottomOfHistoryClearsTheBackToLivePill() {
        for (size, insets) in [(HostRender.Device.iPhone.size, UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)),
                               (Self.duoSize, Self.duoRail)] {
            let controller = HcHistoryViewController(theme: .shinphonyDark)
            ForcedSafeArea.apply(insets, to: controller)
            controller.apply(HcHistoryState(text: historyText(), requestedLines: 200, lineCount: 201, hasMore: true,
                                            newOutput: true, isFetching: false, liveGeneration: 0))
            host(controller, size: size)
            controller.view.layoutIfNeeded()
            let pill = controller.backToLiveButton.convert(controller.backToLiveButton.bounds, to: controller.view)
            let last = lastLineRect(controller)
            XCTAssertLessThanOrEqual(last.maxY, pill.minY + 0.5,
                                     "\(size): last history line \(last) sits under ↓ Back to Live \(pill)")
            let textView = controller.textView
            let maxOffset = textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom
            XCTAssertEqual(textView.contentOffset.y, maxOffset, accuracy: 1, "\(size): opens scrolled to the end")
            XCTAssertGreaterThanOrEqual(textView.verticalScrollIndicatorInsets.bottom + textView.adjustedContentInset.bottom,
                                        textView.frame.maxY - pill.minY - 0.5, "indicator stops above the pill")
        }
    }

    func testP0_3_HistoryStaysInsideDuoRightSafeArea() {
        let controller = HcHistoryViewController(theme: .shinphonyDark)
        ForcedSafeArea.apply(Self.duoRail, to: controller)
        controller.apply(HcHistoryState(text: historyText(rows: 40), requestedLines: 200, lineCount: 41, hasMore: true,
                                        newOutput: false, isFetching: false, liveGeneration: 0))
        host(controller, size: Self.duoSize)
        let safe = controller.view.safeAreaLayoutGuide.layoutFrame
        XCTAssertEqual(safe.maxX, 398, accuracy: 0.5)
        let text = controller.textView.convert(controller.textView.bounds, to: controller.view)
        XCTAssertLessThanOrEqual(text.maxX, safe.maxX + 0.5, "textView \(text) runs behind the Duo rail")
        XCTAssertGreaterThanOrEqual(text.minX, safe.minX - 0.5)
        let older = controller.loadOlderButton.convert(controller.loadOlderButton.bounds, to: controller.view)
        XCTAssertEqual(older.midX, safe.midX, accuracy: 0.5, "Load older centres on the safe area")
        let pill = controller.backToLiveButton.convert(controller.backToLiveButton.bounds, to: controller.view)
        XCTAssertLessThanOrEqual(pill.maxX, safe.maxX + 0.5)
    }
}
#endif
