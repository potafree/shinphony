#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// #890: `VoicePreviewSheetViewController` presents as a compact, content-fitted
/// centred `.formSheet` on iPad / unfolded Duo (not a giant `.pageSheet` + `.medium()`),
/// stays compact on iPhone, and grows cleanly for styles, notes, long text, and AX3.
@MainActor
final class VoicePreviewSheetPresentationUIKitTests: XCTestCase {
    private func makePreview(
        theme: ShinTheme = .appDark,
        text: String = "Add a search box to the notes page and keep the tests passing",
        settings: VoiceSettings = VoiceSettings(),
        note: String = ""
    ) -> VoicePreviewSheetViewController {
        let style = settings.availableStyles.first ?? VoiceSettings.builtInStyles[0]
        return VoicePreviewSheetViewController(
            theme: theme,
            result: VoiceResult(original: text, text: text, style: style, settings: settings, note: note),
            service: FakeVoiceService(),
            target: "Production · fieldnotes",
            onInsert: { _, _ in nil }
        )
    }

    func testIPadFormSheetPresentationUsesCompactPreferredContentSizeForShortTranscript() throws {
        let vc = makePreview()
        let nav = vc.makePresentation()
        HostRender.host(nav, size: HostRender.Device.iPad.size, theme: .dark)

        XCTAssertEqual(nav.modalPresentationStyle, .formSheet,
                       "iPad / unfolded Duo must present Voice Preview as a centred .formSheet, not .pageSheet")
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.width, 480)
        XCTAssertLessThanOrEqual(nav.preferredContentSize.width, 560)
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.height, 300)
        XCTAssertLessThanOrEqual(nav.preferredContentSize.height, 420,
                                 "short 1-line transcript must not inflate into a 688pt empty barn")
        XCTAssertEqual(vc.preferredContentSize.width, nav.preferredContentSize.width, accuracy: 0.5)
        // `UINavigationController` adds its own navigation bar (~50-56pt) to the root's `preferredContentSize`.
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.height, vc.preferredContentSize.height)
        XCTAssertLessThanOrEqual(nav.preferredContentSize.height, vc.preferredContentSize.height + 64)
        XCTAssertEqual(vc.fittingSheetHeight(width: VoicePreviewSheetViewController.formSheetWidth),
                       nav.preferredContentSize.height, accuracy: 12)

        let sheet = try XCTUnwrap(nav.sheetPresentationController)
        XCTAssertEqual(sheet.detents.count, 2)
        XCTAssertNotEqual(sheet.detents.first?.identifier, .medium,
                          "resting detent must be content-fitted, not the 50%-screen .medium() detent")
        XCTAssertEqual(sheet.detents.last?.identifier, .large)
        XCTAssertTrue(sheet.prefersGrabberVisible)
        XCTAssertFalse(sheet.prefersScrollingExpandsWhenScrolledToEdge)
    }

    func testPreferredContentSizeIsPopulatedImmediatelyOnMakePresentation() throws {
        let vc = makePreview()
        let nav = vc.makePresentation()

        XCTAssertEqual(nav.modalPresentationStyle, .formSheet)
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.width, 480)
        XCTAssertLessThanOrEqual(nav.preferredContentSize.width, 560)
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.height, 300)
        XCTAssertLessThanOrEqual(nav.preferredContentSize.height, 420)
        XCTAssertEqual(vc.preferredContentSize.width, nav.preferredContentSize.width, accuracy: 0.5)
        // `UINavigationController` adds its own navigation bar (~50-56pt) to the root's `preferredContentSize`.
        XCTAssertGreaterThanOrEqual(nav.preferredContentSize.height, vc.preferredContentSize.height)
        XCTAssertLessThanOrEqual(nav.preferredContentSize.height, vc.preferredContentSize.height + 64)
        XCTAssertEqual(vc.fittingSheetHeight(width: VoicePreviewSheetViewController.formSheetWidth),
                       nav.preferredContentSize.height, accuracy: 12)
    }

    func testStylesNotesAndLongTranscriptExpandPreferredContentSizeGracefully() throws {
        let shortVC = makePreview()
        let shortNav = shortVC.makePresentation()
        HostRender.host(shortNav, size: HostRender.Device.iPad.size, theme: .dark)
        let shortHeight = shortNav.preferredContentSize.height

        let styledVC = makePreview(settings: VoiceFixtures.settings(post: true))
        let styledNav = styledVC.makePresentation()
        HostRender.host(styledNav, size: HostRender.Device.iPad.size, theme: .dark)
        let styledHeight = styledNav.preferredContentSize.height
        XCTAssertGreaterThan(styledHeight, shortHeight + 20, "visible style row adds height")
        XCTAssertLessThanOrEqual(styledHeight, 420, "short transcript with styles still stays compact")

        let notedVC = makePreview(
            settings: VoiceFixtures.settings(post: true),
            note: "Polish timed out; showing the original transcript instead."
        )
        let notedNav = notedVC.makePresentation()
        HostRender.host(notedNav, size: HostRender.Device.iPad.size, theme: .dark)
        XCTAssertGreaterThan(notedNav.preferredContentSize.height, styledHeight + 10,
                             "error/status note expands the fitted sheet height")

        let longText = (1 ... 12).map {
            "Line \($0): keep the release branch green and verify every layout gate before merging."
        }.joined(separator: "\n")
        let longVC = makePreview(text: longText)
        let longNav = longVC.makePresentation()
        HostRender.host(longNav, size: HostRender.Device.iPad.size, theme: .dark)
        XCTAssertGreaterThan(longNav.preferredContentSize.height, shortHeight + 40,
                             "long transcript expands the resting box")
        XCTAssertLessThanOrEqual(longNav.preferredContentSize.height, 640,
                                 "very long transcript caps cleanly and scrolls inside textView")

        // Live edits update preferredContentSize dynamically.
        shortVC.setTextForTesting(longText)
        shortVC.textViewDidChange(shortVC.textView)
        XCTAssertGreaterThan(shortNav.preferredContentSize.height, shortHeight + 40)
    }

    func testCompactIPhoneSheetRemainsCompactAndAX3ExpandsHeightAndStacksButtons() throws {
        let regularVC = makePreview(settings: VoiceFixtures.settings(post: true))
        let regularNav = regularVC.makePresentation()
        HostRender.host(regularNav, size: HostRender.Device.iPhone.size, theme: .dark)
        let regularHeight = regularNav.preferredContentSize.height
        let regularTextFont = try XCTUnwrap(regularVC.textView.font).pointSize
        XCTAssertEqual(regularVC.buttonsRow.axis, .horizontal)
        XCTAssertGreaterThanOrEqual(regularHeight, 300)
        XCTAssertLessThanOrEqual(regularHeight, 420)
        let sheet = try XCTUnwrap(regularNav.sheetPresentationController)
        XCTAssertTrue(sheet.prefersGrabberVisible)
        XCTAssertEqual(sheet.detents.count, 2)
        XCTAssertEqual(sheet.detents.last?.identifier, .large)

        let ax3VC = makePreview(settings: VoiceFixtures.settings(post: true))
        let ax3Nav = ax3VC.makePresentation()
        HostRender.host(ax3Nav, size: HostRender.Device.iPhone.size, theme: .dark,
                        contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(ax3VC.buttonsRow.axis, .vertical)
        XCTAssertGreaterThan(ax3Nav.preferredContentSize.height, regularHeight + 100,
                             "AX3 stacked buttons + larger type must grow the fitted sheet height")
        let ax3TextFont = try XCTUnwrap(ax3VC.textView.font).pointSize
        XCTAssertGreaterThan(ax3TextFont, regularTextFont + 5,
                             "transcript editor font must scale at AX3")
    }
}
#endif
