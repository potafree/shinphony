#if canImport(UIKit)
import HostRender
import ShinDesign
import TerminalUI
import UIKit
import XCTest

/// F6 (#756, spec B6): Clean Up & Copy is a themed inset-grouped page with
/// Cancel and Copy in the navigation bar, a preview that follows Dynamic
/// Type and 44 pt rows.
@MainActor
final class F6CleanUpCopyPanelTests: XCTestCase {
    private static let source = "> hello\n> world\n>\n> https://example.com/ii-infr\nas-mono/pull/444"

    private func hosted(
        theme: ShinTheme = .appLight, device: HostRender.Device = .iPhone,
        category: UIContentSizeCategory = .large
    ) -> (CleanUpCopyPanelViewController, UINavigationController) {
        let panel = CleanUpCopyPanelViewController(source: Self.source, theme: theme)
        let nav = UINavigationController(rootViewController: panel)
        HostRender.host(nav, size: device.size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
        return (panel, nav)
    }

    private func find(_ id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id { return view }
        for subview in view.subviews {
            if let found = find(id, in: subview) { return found }
        }
        return nil
    }

    func testThePanelIsAThemedInsetGroupedTable() throws {
        for theme in [ShinTheme.appLight, .appDark] {
            let (panel, _) = hosted(theme: theme)
            XCTAssertEqual(panel.tableView.style, .insetGrouped)
            XCTAssertEqual(panel.componentTheme, theme)
            XCTAssertEqual(panel.view.backgroundColor, theme.groupedListBackground.uiColor)
            XCTAssertEqual(panel.tableView.backgroundColor, theme.groupedListBackground.uiColor)
            XCTAssertEqual(panel.previewTextView.textColor, theme.text.uiColor)
        }
    }

    func testSwitchesAreThemeSwitchesWithTheirIdentifiers() throws {
        let (panel, _) = hosted(theme: .appDark)
        for id in ["cleanCopy.joinSwitch", "cleanCopy.quotesSwitch", "cleanCopy.linksSwitch"] {
            let control = try XCTUnwrap(find(id, in: panel.view) as? UISwitch, id)
            XCTAssertEqual(control.onTintColor, ShinTheme.appDark.switchOnTint.uiColor, id)
            XCTAssertTrue(control.superview is ShinSwitch, id)
        }
    }

    func testCancelAndCopyLiveInTheNavigationBar() throws {
        let (panel, _) = hosted()
        XCTAssertEqual(panel.title, "Clean Up & Copy")
        XCTAssertEqual(panel.navigationItem.leftBarButtonItem?.accessibilityIdentifier, "cleanCopy.cancelButton")
        XCTAssertEqual(panel.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "cleanCopy.copyButton")
        XCTAssertEqual(panel.navigationItem.rightBarButtonItem?.title, "Copy")
        XCTAssertNil(find("cleanCopy.cancelButton", in: panel.view), "no footer Cancel button in the content")
        XCTAssertNil(find("cleanCopy.copyButton", in: panel.view), "no footer Copy button in the content")
    }

    func testCopyWritesThePreviewAndCancelReportsOnce() throws {
        let (panel, _) = hosted()
        var written: [String] = []
        var copied = 0
        var cancelled = 0
        panel.clipboardWriter = { written.append($0); return true }
        panel.onDidCopy = { copied += 1 }
        panel.onCancel = { cancelled += 1 }
        panel.setQuotePrefixRemoved(true)
        panel.applyCleanup()
        panel.copyPreview()
        XCTAssertEqual(written.count, 1)
        XCTAssertFalse(written[0].contains(">"), written[0])
        XCTAssertEqual(copied, 1)
        panel.cancel()
        XCTAssertEqual(cancelled, 1)
    }

    func testUndoIsOfferedOnlyWhenThereIsAChange() throws {
        let (panel, _) = hosted()
        let undo = try XCTUnwrap(panel.actionCell("cleanCopy.undoButton"))
        XCTAssertTrue(undo.accessibilityTraits.contains(.notEnabled))
        panel.setQuotePrefixRemoved(true)
        panel.applyCleanup()
        let after = try XCTUnwrap(panel.actionCell("cleanCopy.undoButton"))
        XCTAssertFalse(after.accessibilityTraits.contains(.notEnabled))
        panel.undoChange()
        XCTAssertEqual(panel.previewTextView.text, Self.source)
    }

    func testActionRowsAndSwitchRowsAreAtLeastFortyFourPointsTall() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraLarge] {
            let (panel, _) = hosted(category: category)
            for id in ["cleanCopy.applyButton", "cleanCopy.restoreButton", "cleanCopy.undoButton"] {
                let cell = try XCTUnwrap(panel.actionCell(id), id)
                XCTAssertGreaterThanOrEqual(cell.bounds.height, 44, "\(id) at \(category.rawValue)")
                XCTAssertTrue(cell.accessibilityTraits.contains(.button), id)
            }
            for id in ["cleanCopy.joinSwitch", "cleanCopy.quotesSwitch", "cleanCopy.linksSwitch"] {
                let control = try XCTUnwrap(find(id, in: panel.view)?.superview, id)
                XCTAssertGreaterThanOrEqual(control.bounds.height, 44, "\(id) at \(category.rawValue)")
            }
        }
    }

    func testThePreviewFontFollowsDynamicType() throws {
        let (regular, _) = hosted(category: .large)
        let (large, _) = hosted(category: .accessibilityExtraLarge)
        let base = try XCTUnwrap(regular.previewTextView.font).pointSize
        let scaled = try XCTUnwrap(large.previewTextView.font).pointSize
        XCTAssertGreaterThan(scaled, base + 4, "AX3 preview \(scaled) vs default \(base)")
        XCTAssertTrue(try XCTUnwrap(regular.previewTextView.font).fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
    }

    func testHostRendersThePanelOnPhoneAndPadInBothThemesAndSizes() throws {
        var written: Set<String> = []
        for (deviceName, device) in [("iphone", HostRender.Device.iPhone), ("ipad", .iPad)] {
            for theme in [ShinTheme.appLight, .appDark] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                    let (_, nav) = hosted(theme: theme, device: device, category: category)
                    let host: HostRender.Theme = theme.isDark ? .dark : .light
                    let data = try HostRender.png(
                        of: nav, size: device.size, theme: host, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 5000)
                    let name = "f6-cleanup-\(deviceName)-\(host.rawValue)-\(sizeName)"
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(data, name: name, to: directory)
                    }
                    written.insert(name)
                }
            }
        }
        XCTAssertEqual(written.count, 8)
    }
}
#endif
