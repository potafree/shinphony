import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class FakeThemeApplier: ThemeApplying {
    private(set) var applied: [AppColorMode] = []
    func applyAppearance(_ mode: AppColorMode) { applied.append(mode) }
    func reset() { applied = [] }
}

@MainActor
final class SettingsUIKitTests: XCTestCase {
    private func makeModel(mode: AppColorMode = .dark) async -> (AppearanceSettingsModel, FakeThemeApplier) {
        let applier = FakeThemeApplier()
        let model = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())),
            applier: applier
        )
        await model.load()
        if mode != .system { _ = model.select(mode); applier.reset() }
        return (model, applier)
    }

    func testRootSectionsRowsAndVersionFooter() async {
        let (model, _) = await makeModel()
        let vc = SettingsRootViewController(theme: .shinphonyDark, model: model, appVersion: "1.2.3", appBuild: "42")
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        // F2 (#752): one group per category; About's own group is gone.
        XCTAssertEqual(vc.groupedRows, [[.appearance, .terminal], [.notifications]])
        XCTAssertEqual(vc.sectionCount, 2)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 2)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 1), 1)
        XCTAssertEqual(vc.title, "Settings")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always)
        XCTAssertTrue(vc.footerText(forSection: vc.sectionCount - 1)?.contains("1.2.3") == true)
        XCTAssertTrue(vc.footerText(forSection: vc.sectionCount - 1)?.contains("42") == true)
        XCTAssertEqual(vc.appearanceValueText, "Dark")
    }

    /// NR-99: the app's Notifications, Security and Device keys pages hang off the root; unset rows stay hidden.
    func testRootM4RowsCallTheAppsPagesInOrder() async throws {
        let (model, _) = await makeModel()
        let vc = SettingsRootViewController(theme: .shinphonyDark, model: model, appVersion: "1.2.3", appBuild: "42")
        var opened: [String] = []
        vc.onNotifications = { _ in opened.append("notifications") }
        vc.onSecurity = { _ in opened.append("security") }
        vc.onDeviceKeys = { _ in opened.append("keys") }
        let navigation = UINavigationController(rootViewController: vc)
        HostRender.host(navigation, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.mainRows, [.appearance, .terminal, .notifications, .security, .deviceKeys])
        XCTAssertEqual(vc.groupedRows, [[.appearance, .terminal], [.notifications], [.security, .deviceKeys]])
        let paths = [(0, 0), (1, 0), (0, 1), (0, 2), (1, 2)].map { IndexPath(row: $0.0, section: $0.1) }
        let titles = paths.map { vc.tableView(vc.tableView, cellForRowAt: $0).textLabel?.text ?? "" }
        XCTAssertEqual(titles, ["Appearance", "Terminal", "Notifications", "Security", "SSH Keys"])
        for path in paths[2...] { vc.tableView(vc.tableView, didSelectRowAt: path) }
        XCTAssertEqual(opened, ["notifications", "security", "keys"])
        vc.onSecurity = nil
        vc.onDeviceKeys = nil
        XCTAssertEqual(vc.mainRows, [.appearance, .terminal, .notifications])
    }

    /// NR-98d: the settings tables and the licence text had only inequality width constraints (ambiguous width).
    func testSettingsPagesHaveAnUnambiguousFullWidth() async throws {
        let (model, _) = await makeModel()
        let size = HostRender.Device.iPhone.size
        let pages: [UIViewController] = [
            SettingsRootViewController(theme: .shinphonyDark, model: model, appVersion: "1.2.3", appBuild: "42"),
            LicenceDetailViewController(theme: .shinphonyDark, entry: LicenceEntry(name: "libssh2", text: "BSD")),
        ]
        for vc in pages {
            HostRender.host(vc, size: size, theme: .dark)
            vc.view.layoutIfNeeded()
            let content = try XCTUnwrap(vc.view.subviews.first { $0 is UIScrollView })
            XCTAssertFalse(content.hasAmbiguousLayout, "\(type(of: vc)) width is ambiguous")
            XCTAssertEqual(content.frame.width, size.width - 32, accuracy: 0.5, "\(type(of: vc))")
        }
    }

    func testLicencesPageListsEachLicenceUnderTheAmericanSpelling() {
        let entry = LicenceEntry(name: "libssh2", version: "1.11", text: "BSD")
        let vc = LicencesViewController(theme: .shinphonyDark, licences: [entry])
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.title, "Open-source licenses")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertEqual(vc.tableView.numberOfSections, 1)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 1)
        let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: 0))
        XCTAssertEqual(cell.textLabel?.text, "libssh2")
        XCTAssertEqual(cell.accessoryType, .disclosureIndicator)
    }

    func testAppearanceSelectionPersistsAndAppliesOnceViaUI() async {
        let (model, applier) = await makeModel(mode: .system)
        let vc = AppearanceViewController(theme: .shinphonyDark, model: model)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.selectRow(at: 2)

        XCTAssertEqual(applier.applied, [.light])
        XCTAssertEqual(model.current, .light)
        vc.selectRow(at: 2)
        XCTAssertEqual(applier.applied, [.light])
    }

    func testAccessibilityLabelsOnAppearanceRows() async {
        let (model, _) = await makeModel()
        let vc = AppearanceViewController(theme: .shinphonyDark, model: model)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.tableView.reloadData()
        vc.tableView.layoutIfNeeded()
        let cells = vc.tableView.visibleCells
        XCTAssertEqual(cells.count, 3)
        for cell in cells {
            XCTAssertFalse((cell.accessibilityLabel ?? "").isEmpty)
            XCTAssertFalse(cell.textLabel?.text?.isEmpty ?? true)
            XCTAssertEqual(cell.textLabel?.numberOfLines, 0)
        }
        XCTAssertTrue(cells.contains { $0.accessibilityTraits.contains(.selected) })
        XCTAssertTrue(cells.contains { $0.accessoryType == .checkmark })
    }

    func testLicenceDetailTextViewMonospacedSelectable() {
        let entry = LicenceEntry(name: "libssh2", text: "BSD-3-Clause\nsample text")
        let vc = LicenceDetailViewController(theme: .shinphonyDark, entry: entry)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.text, entry.text)
        XCTAssertFalse(vc.isTextEditable)
        XCTAssertTrue(vc.isTextSelectable)
        XCTAssertTrue(vc.textFont?.fontName.lowercased().contains("mono") == true, vc.textFont?.fontName ?? "nil")
    }

    private func rowHeights(_ vc: SettingsListViewController, category: UIContentSizeCategory) -> [CGFloat] {
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: category)
        vc.tableView.reloadData()
        vc.tableView.layoutIfNeeded()
        return vc.tableView.visibleCells.sorted { $0.frame.minY < $1.frame.minY }.map(\.frame.height)
    }

    private func assertLabelsNotTruncated(_ vc: SettingsListViewController) {
        for cell in vc.tableView.visibleCells {
            guard let label = cell.textLabel, let text = label.text, !text.isEmpty else { continue }
            let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 1, fitted.height, "truncated: \(text)")
            XCTAssertEqual(label.numberOfLines, 0)
        }
    }

    func testAX5RootCellHeightsGrowAndLabelsNotTruncated() async {
        let (model, _) = await makeModel()
        let vc = SettingsRootViewController(theme: .shinphonyDark, model: model, appVersion: "1.2.3", appBuild: "42")
        let large = rowHeights(vc, category: .large)
        let ax5 = rowHeights(vc, category: .accessibilityExtraExtraLarge)
        XCTAssertEqual(large.count, ax5.count)
        for (a, b) in zip(ax5, large) { XCTAssertGreaterThan(a, b) }
        assertLabelsNotTruncated(vc)
    }

    func testAX5AppearanceCellHeightsGrowAndLabelsNotTruncated() async {
        let (model, _) = await makeModel()
        let vc = AppearanceViewController(theme: .shinphonyDark, model: model)
        let large = rowHeights(vc, category: .large)
        let ax5 = rowHeights(vc, category: .accessibilityExtraExtraLarge)
        XCTAssertGreaterThan(ax5.reduce(0, +), large.reduce(0, +))
        assertLabelsNotTruncated(vc)
    }

    /// Issue #661: a row owns its identifier; a cell reused from Voice input (or reloaded) must not keep
    /// `settings.row.voice`. (The last row was About until F2 merged it into Help & privacy.)
    func testRootLastRowIdentifierIsNotStaleVoiceOnReuseAndReload() async throws {
        let (model, _) = await makeModel()
        let vc = SettingsRootViewController(theme: .shinphonyDark, model: model, appVersion: "1.2.3", appBuild: "42")
        vc.onVoice = { _ in }
        vc.onHelp = { _ in }
        HostRender.host(vc, size: CGSize(width: 393, height: 120), theme: .dark)
        vc.view.layoutIfNeeded()
        let voiceIndex = IndexPath(row: try XCTUnwrap(vc.groupedRows[0].firstIndex(of: .voice)), section: 0)
        let helpIndex = IndexPath(row: 0, section: vc.sectionCount - 1)
        vc.tableView.scrollToRow(at: voiceIndex, at: .top, animated: false)
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(vc.tableView.cellForRow(at: voiceIndex)?.accessibilityIdentifier, "settings.row.voice")

        vc.tableView.scrollToRow(at: helpIndex, at: .top, animated: false)
        vc.tableView.layoutIfNeeded()
        let helpCell = try XCTUnwrap(vc.tableView.cellForRow(at: helpIndex))
        XCTAssertEqual(helpCell.accessibilityIdentifier, "settings.row.help")

        vc.tableView.reloadData()
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(vc.tableView.cellForRow(at: helpIndex)?.accessibilityIdentifier, "settings.row.help")

        vc.tableView.scrollToRow(at: voiceIndex, at: .top, animated: false)
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(vc.tableView.cellForRow(at: voiceIndex)?.accessibilityIdentifier, "settings.row.voice")
    }

    /// Issue #661: every row identifier across the groups is present and unique.
    func testRootRowIdentifiersAreUniqueAcrossGroups() async throws {
        let (model, _) = await makeModel()
        let vc = SettingsRootViewController(theme: .shinphonyDark, model: model, appVersion: "1.2.3", appBuild: "42")
        vc.onVoice = { _ in }
        vc.onHelp = { _ in }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        var identifiers: [String] = []
        for section in 0..<vc.tableView.numberOfSections {
            for row in 0..<vc.tableView.numberOfRows(inSection: section) {
                let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: row, section: section))
                identifiers.append(try XCTUnwrap(cell.accessibilityIdentifier))
            }
        }
        XCTAssertEqual(Set(identifiers).count, identifiers.count, "duplicate settings row identifiers: \(identifiers)")
        XCTAssertEqual(Set(identifiers), Set(vc.mainRows.map { "settings.row.\($0)" }))
    }

    func testHostRenders8Combinations() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light)
        ]
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ size: CGSize, _ hostTheme: HostRender.Theme, _ theme: ShinTheme,
                    corner: ShinColor? = nil) throws {
            let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            try assertOutsideContentEqualsGroupedBackground(data, theme: theme, color: corner)
            if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
        }
        for (themeName, theme, hostTheme) in themes {
            let applier = FakeThemeApplier()
            let model = AppearanceSettingsModel(
                store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())),
                applier: applier
            )
            await model.load()
            _ = model.select(.dark)
            let root = SettingsRootViewController(theme: theme, model: model, appVersion: "1.2.3", appBuild: "42")
            try render("nr69a-settings-root-iphone-\(themeName)", root, HostRender.Device.iPhone.size, hostTheme, theme)
            let appearance = AppearanceViewController(theme: theme, model: model)
            try render("nr69a-settings-appearance-iphone-\(themeName)", appearance, HostRender.Device.iPhone.size, hostTheme, theme)
            let licences = LicencesViewController(theme: theme, licences: LicenceCatalog.load())
            try render("nr69a-settings-licences-iphone-\(themeName)", licences, HostRender.Device.iPhone.size, hostTheme, theme)
            let ipadRoot = SettingsRootViewController(theme: theme, model: model, appVersion: "1.2.3", appBuild: "42")
            try render("nr69a-settings-root-ipad-\(themeName)", ipadRoot, HostRender.Device.iPad.size, hostTheme, theme,
                       corner: theme.sidebar)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 8) }
    }

    /// Samples the top-left corner pixel (outside any grouped content) and compares it with the grouped-background token (`theme.canvas`).
    private func assertOutsideContentEqualsGroupedBackground(_ png: Data, theme: ShinTheme, color: ShinColor? = nil) throws {
        guard let image = UIImage(data: png), let cg = image.cgImage else {
            XCTFail("cannot decode render"); return
        }
        let provider = cg.dataProvider!
        let data = provider.data! as Data
        let bpr = cg.bytesPerRow
        func pixel(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            let offset = y * bpr + x * 4
            return (Int(data[offset]), Int(data[offset + 1]), Int(data[offset + 2]))
        }
        let (r, g, b) = pixel(4, 4)
        let expected = color ?? theme.groupedListBackground
        XCTAssertEqual(r, Int(expected.red * 255 + 0.5), accuracy: 2)
        XCTAssertEqual(g, Int(expected.green * 255 + 0.5), accuracy: 2)
        XCTAssertEqual(b, Int(expected.blue * 255 + 0.5), accuracy: 2)
    }
}
#endif
