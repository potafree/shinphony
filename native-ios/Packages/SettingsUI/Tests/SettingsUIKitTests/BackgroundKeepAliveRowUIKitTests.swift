import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// TF237 PR-C (#826): the Settings root `Background Keepalive` row used the full `summary`
/// (`"Most Recent · Read + Keep Latest"`) in a legacy `.value1` cell, wrapping to four lines and clipping into the
/// rows above and below. The row now shows `shortSummary` on one line, while AX `.subtitle` cells keep wrapping.
@MainActor
final class BackgroundKeepAliveRowUIKitTests: XCTestCase {
    private func makeRoot(theme: ShinTheme) async -> (SettingsRootViewController, BackgroundKeepAliveSettingsModel) {
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await appearance.load()
        let keepAlive = BackgroundKeepAliveSettingsModel(
            store: DefaultsBackgroundKeepAliveStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await keepAlive.load()
        let root = SettingsRootViewController(theme: theme, model: appearance, appVersion: "1.2.3", appBuild: "42")
        root.backgroundKeepAlive = keepAlive
        return (root, keepAlive)
    }

    private func rowPath(_ row: SettingsRootViewController.MainRow, in root: SettingsRootViewController) -> IndexPath? {
        for (section, rows) in root.groupedRows.enumerated() {
            if let index = rows.firstIndex(of: row) { return IndexPath(row: index, section: section) }
        }
        return nil
    }

    func testRootBackgroundKeepAliveRowIsSingleLineAtLarge() async throws {
        let (root, keepAlive) = await makeRoot(theme: .appLight)
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(
            nav, size: CGSize(width: 393, height: 852), theme: .light, contentSizeCategory: .large)
        root.tableView.layoutIfNeeded()

        let path = try XCTUnwrap(rowPath(.backgroundKeepAlive, in: root))
        // The laid-out cell in the table; a fresh `cellForRowAt` has zero-width labels.
        let cell = try XCTUnwrap(
            root.tableView.visibleCells.first { $0.accessibilityIdentifier == "settings.row.backgroundKeepAlive" })
        XCTAssertEqual(keepAlive.shortSummary, "Most Recent")
        XCTAssertEqual(cell.textLabel?.text, "Keepalive", "the short row label")
        XCTAssertEqual(cell.detailTextLabel?.text, "Most Recent")
        XCTAssertEqual(cell.detailTextLabel?.numberOfLines, 1)
        XCTAssertEqual(cell.detailTextLabel?.lineBreakMode, .byTruncatingTail)
        XCTAssertEqual(
            cell.accessibilityLabel, "Background Keepalive, Most Recent · Read + Keep Latest",
            "VoiceOver still reads the full summary")

        // 0 truncation at 393 pt: the full value fits in the label's laid-out width.
        let detail = try XCTUnwrap(cell.detailTextLabel)
        XCTAssertGreaterThan(detail.bounds.width, 0)
        XCTAssertLessThanOrEqual(
            detail.intrinsicContentSize.width, detail.bounds.width + 1,
            "the full value fits without a `…` at 393 pt")

        let frame = root.tableView.rectForRow(at: path)
        XCTAssertLessThanOrEqual(frame.height, 60, "the value1 row is no taller than one line of detail")
        if path.row + 1 < root.groupedRows[path.section].count {
            let below = root.tableView.rectForRow(at: IndexPath(row: path.row + 1, section: path.section))
            XCTAssertGreaterThanOrEqual(below.minY + 0.5, frame.maxY, "rows never overlap")
        }
    }

    func testRootBackgroundKeepAliveAXDetailKeepsWrappingWithoutTruncation() async throws {
        let (root, _) = await makeRoot(theme: .appLight)
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(
            nav, size: CGSize(width: 393, height: 1_600), theme: .light,
            contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        root.tableView.layoutIfNeeded()

        // The laid-out cell in the table, not a fresh `cellForRowAt` (a detached cell has zero-width labels).
        let cell = try XCTUnwrap(
            root.tableView.visibleCells.first { $0.accessibilityIdentifier == "settings.row.backgroundKeepAlive" })
        XCTAssertEqual(cell.textLabel?.numberOfLines, 0)
        XCTAssertEqual(cell.detailTextLabel?.numberOfLines, 0)
        XCTAssertEqual(cell.detailTextLabel?.lineBreakMode, .byWordWrapping)
        let label = try XCTUnwrap(cell.detailTextLabel)
        XCTAssertGreaterThan(label.bounds.width, 0, "the AX cell laid out with a real width")
        let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
        XCTAssertGreaterThanOrEqual(label.bounds.height + 1, fitted.height, "AX detail text is never truncated")
    }

    /// Tier A evidence: Settings root with `backgroundKeepAlive` wired, iPhone, Dark and Light, Large and AX3.
    /// Written as `settings-keepalive-*` only when `HOSTRENDER_OUT` is set.
    func testHostRendersSettingsRootWithBackgroundKeepalive() async throws {
        var written = 0
        for (name, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                    ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (sizeName, category) in [("large", UIContentSizeCategory.large),
                                         ("ax3", .accessibilityExtraExtraExtraLarge)] {
                let (root, _) = await makeRoot(theme: theme)
                let nav = UINavigationController(rootViewController: root)
                let data = try HostRender.png(
                    of: nav, size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: category)
                XCTAssertGreaterThan(data.count, 5_000, "\(name)-\(sizeName)")
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(
                        data, name: "settings-keepalive-iphone-\(name)-\(sizeName)", to: directory)
                }
                written += 1
            }
        }
        XCTAssertEqual(written, 4)
    }
}
#endif
