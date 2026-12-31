import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// Wave R5a (#691): Settings root badges/values/large title, regular-width split, Pro hero/cards/footer
/// and the full tier-A render matrix.
@MainActor
final class SettingsRedesignUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func find(_ identifier: String, in root: UIView) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        return descendants(of: root).first { $0.accessibilityIdentifier == identifier }
    }

    private func labels(in root: UIView) -> [UILabel] {
        descendants(of: root).compactMap { $0 as? UILabel }
    }

    private func buttons(in root: UIView) -> [ShinButtonBase] {
        descendants(of: root).compactMap { $0 as? ShinButtonBase }
    }

    private func makeModels() async -> (AppearanceSettingsModel, HomeLayoutSettingsModel, TerminalAppearanceSettingsModel) {
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await appearance.load()
        let layout = HomeLayoutSettingsModel(
            store: DefaultsHomeLayoutStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await layout.load()
        let terminal = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await terminal.load()
        return (appearance, layout, terminal)
    }

    private func makeRoot(theme: ShinTheme) async -> SettingsRootViewController {
        let (appearance, layout, terminal) = await makeModels()
        let root = SettingsRootViewController(
            theme: theme, model: appearance, appVersion: "1.2.3", appBuild: "42",
            terminal: terminal, terminalFonts: TerminalFontProvider(fontDirectory: nil))
        root.homeLayout = layout
        root.onNotifications = { _ in }
        root.onSecurity = { _ in }
        root.onDeviceKeys = { _ in }
        root.onVoice = { _ in }
        root.onHelp = { _ in }
        return root
    }

    /// Samples a rendered badge image in 0...255 sRGB.
    private func pixel(_ image: UIImage, at point: CGPoint) -> (Int, Int, Int) {
        guard let cg = image.cgImage else { return (-1, -1, -1) }
        let width = cg.width
        let height = cg.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let space = CGColorSpaceCreateDeviceRGB()
        let info = CGImageAlphaInfo.premultipliedLast.rawValue
        guard let context = CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
            space: space, bitmapInfo: info) else { return (-1, -1, -1) }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        let scale = max(image.scale, 1)
        let x = min(width - 1, max(0, Int(point.x * scale)))
        let y = min(height - 1, max(0, Int(point.y * scale)))
        let offset = (y * width + x) * 4
        return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
    }

    private func rowIdentifiers(_ vc: SettingsRootViewController) -> [String] {
        var ids: [String] = []
        for section in 0..<vc.tableView.numberOfSections {
            for row in 0..<vc.tableView.numberOfRows(inSection: section) {
                let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: row, section: section))
                if let id = cell.accessibilityIdentifier { ids.append(id) }
            }
        }
        return ids
    }

    private func assertColor(_ rgb: (Int, Int, Int), equals color: ShinColor, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rgb.0, Int(color.red * 255 + 0.5), accuracy: 2, message, file: file, line: line)
        XCTAssertEqual(rgb.1, Int(color.green * 255 + 0.5), accuracy: 2, message, file: file, line: line)
        XCTAssertEqual(rgb.2, Int(color.blue * 255 + 0.5), accuracy: 2, message, file: file, line: line)
    }

    // MARK: Root

    func testRootRowsHave28ptIconBadgesValuesAndChevrons() async throws {
        for (name, theme, hostTheme) in [
            ("light", ShinTheme.appLight, HostRender.Theme.light),
            ("dark", ShinTheme.appDark, HostRender.Theme.dark),
        ] {
            let vc = await makeRoot(theme: theme)
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: hostTheme)
            XCTAssertEqual(vc.view.backgroundColor, theme.isDark ? theme.canvas.uiColor : theme.surfaceRaised.uiColor)
            XCTAssertEqual(vc.tableView.backgroundColor, vc.view.backgroundColor)
            let rows: [(IndexPath, String)] = vc.groupedRows.enumerated().flatMap { section, group in
                group.enumerated().map { (IndexPath(row: $0.offset, section: section), "settings.row.\($0.element)") }
            }
            XCTAssertEqual(rows.count, vc.mainRows.count)
            let mainSection = 0
            for (indexPath, expectedID) in rows {
                let cell = vc.tableView(vc.tableView, cellForRowAt: indexPath)
                XCTAssertEqual(cell.accessibilityIdentifier, expectedID)
                XCTAssertEqual(cell.accessoryType, .disclosureIndicator, expectedID)
                XCTAssertFalse(cell.textLabel?.text?.isEmpty ?? true, expectedID)
                let badge = try XCTUnwrap(cell.imageView?.image, "\(name): \(expectedID) has no 28pt badge")
                XCTAssertEqual(badge.size, CGSize(width: 28, height: 28), "\(name): \(expectedID)")
                assertColor(pixel(badge, at: CGPoint(x: 3, y: 14)), equals: theme.surfaceRaised,
                            "\(name): \(expectedID) badge background")
            }
            let appearance = try XCTUnwrap(vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: mainSection)))
            XCTAssertEqual(appearance.detailTextLabel?.text, vc.appearanceValueText)
            let layoutRow = try XCTUnwrap(vc.mainRows.firstIndex(of: .homeLayout))
            let layoutCell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: layoutRow, section: mainSection))
            XCTAssertEqual(layoutCell.textLabel?.text, "Home layout")
            XCTAssertEqual(layoutCell.detailTextLabel?.text, "Cards")
            let terminalRow = try XCTUnwrap(vc.mainRows.firstIndex(of: .terminal))
            let terminalCell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: terminalRow, section: mainSection))
            XCTAssertEqual(terminalCell.detailTextLabel?.text, vc.terminalValueText)
        }
    }

    func testIconBadgesAreMonochromeAndStatusTintsKeepTheirColour() throws {
        let light = try XCTUnwrap(SettingsIconBadge.image(symbol: "gearshape", theme: .appLight))
        let dark = try XCTUnwrap(SettingsIconBadge.image(symbol: "gearshape", theme: .appDark))
        XCTAssertEqual(SettingsIconBadge.size, 28)
        XCTAssertEqual(light.size, CGSize(width: 28, height: 28))
        XCTAssertEqual(dark.size, CGSize(width: 28, height: 28))
        // Light: darkest glyph pixel is the text token, not a colour accent.
        var lightDarkest: (Int, Int, Int) = (255, 255, 255)
        for x in 0..<28 {
            for y in 0..<28 {
                let rgb = pixel(light, at: CGPoint(x: x, y: y))
                if rgb.0 + rgb.1 + rgb.2 < lightDarkest.0 + lightDarkest.1 + lightDarkest.2 { lightDarkest = rgb }
            }
        }
        XCTAssertLessThan(abs(lightDarkest.0 - Int(ShinTheme.appLight.text.red * 255)), 30, "\(lightDarkest)")
        XCTAssertLessThan(abs(lightDarkest.1 - Int(ShinTheme.appLight.text.green * 255)), 30, "\(lightDarkest)")
        // Dark: brightest glyph pixel is the light text token.
        var darkBrightest: (Int, Int, Int) = (0, 0, 0)
        for x in 0..<28 {
            for y in 0..<28 {
                let rgb = pixel(dark, at: CGPoint(x: x, y: y))
                if rgb.0 + rgb.1 + rgb.2 > darkBrightest.0 + darkBrightest.1 + darkBrightest.2 { darkBrightest = rgb }
            }
        }
        XCTAssertGreaterThan(darkBrightest.0, 180, "\(darkBrightest)")
        XCTAssertGreaterThan(darkBrightest.1, 180, "\(darkBrightest)")
        XCTAssertGreaterThan(darkBrightest.2, 180, "\(darkBrightest)")
        // Status/destructive tint: a danger-tinted glyph keeps its red instead of flattening to text colour.
        let danger = try XCTUnwrap(SettingsIconBadge.image(
            symbol: "exclamationmark.triangle", theme: .appLight, glyphColor: ShinTheme.appLight.danger))
        var mostSaturated: (Int, Int, Int) = (255, 255, 255)
        for x in 0..<28 {
            for y in 0..<28 {
                let rgb = pixel(danger, at: CGPoint(x: x, y: y))
                if rgb.0 - rgb.1 > mostSaturated.0 - mostSaturated.1 { mostSaturated = rgb }
            }
        }
        XCTAssertGreaterThan(mostSaturated.0 - mostSaturated.1, 60, "\(mostSaturated)")
    }

    func testRootLargeTitleIsSettingsAlways() async {
        let vc = await makeRoot(theme: .appLight)
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
        XCTAssertEqual(vc.title, "Settings")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always)
        XCTAssertTrue(nav.navigationBar.prefersLargeTitles)
    }

    func testRootRegularWidthShowsCategorySidebarAndReadableList() async throws {
        for size in [CGSize(width: 1366, height: 1024), CGSize(width: 834, height: 1194)] {
            let vc = await makeRoot(theme: .appLight)
            HostRender.host(vc, size: size, theme: .light)
            vc.view.layoutIfNeeded()
            let sidebar = try XCTUnwrap(find("settings.sidebar", in: vc.view),
                                        "no category sidebar at \(size.width)")
            let sidebarFrame = sidebar.convert(sidebar.bounds, to: vc.view)
            let listFrame = vc.tableView.convert(vc.tableView.bounds, to: vc.view)
            XCTAssertGreaterThanOrEqual(sidebarFrame.width, 220, "sidebar too narrow")
            XCTAssertGreaterThanOrEqual(sidebarFrame.height, size.height - 1)
            XCTAssertGreaterThanOrEqual(listFrame.minX, sidebarFrame.maxX - 0.5, "list overlaps sidebar")
            XCTAssertLessThanOrEqual(listFrame.width, 640.5, "list wider than readable width")
            let rightMid = (sidebarFrame.maxX + size.width) / 2
            XCTAssertEqual(listFrame.midX, rightMid, accuracy: 2, "list not centred in detail pane")
            for category in ["general", "notifications", "security", "support"] {
                XCTAssertNotNil(find("settings.sidebar.\(category)", in: vc.view), category)
            }
            XCTAssertNil(find("settings.sidebar.pro", in: vc.view))
            // General carries Appearance, Home layout, Terminal, Voice input; Security carries
            // Security and Device keys, and every iPhone row is reachable in some category.
            XCTAssertEqual(rowIdentifiers(vc), [
                "settings.row.appearance", "settings.row.homeLayout", "settings.row.terminal", "settings.row.voice",
            ], "iPad General rows")
            let security = try XCTUnwrap(find("settings.sidebar.security", in: vc.view) as? UIControl)
            security.sendActions(for: .touchUpInside)
            vc.view.layoutIfNeeded()
            XCTAssertEqual(rowIdentifiers(vc), ["settings.row.security", "settings.row.deviceKeys"], "iPad Security rows")

            let compact = await makeRoot(theme: .appLight)
            HostRender.host(compact, size: HostRender.Device.iPhone.size, theme: .light)
            if let sidebar = find("settings.sidebar", in: compact.view) {
                XCTAssertTrue(sidebar.isHidden, "compact settings must not show the sidebar")
            }
            let compactFrame = compact.tableView.convert(compact.tableView.bounds, to: compact.view)
            XCTAssertEqual(compactFrame.width, HostRender.Device.iPhone.size.width - 32, accuracy: 0.5)
            let phoneRows = rowIdentifiers(compact)
            XCTAssertEqual(Set(phoneRows).count, phoneRows.count)
            XCTAssertTrue(phoneRows.contains("settings.row.voice"))
            XCTAssertTrue(phoneRows.contains("settings.row.deviceKeys"))

            // Walk every category and compare its union with the compact row set.
            let general = try XCTUnwrap(find("settings.sidebar.general", in: vc.view) as? UIControl)
            general.sendActions(for: .touchUpInside)
            vc.view.layoutIfNeeded()
            var union = Set<String>()
            for category in ["general", "notifications", "security", "support"] {
                let control = try XCTUnwrap(find("settings.sidebar.\(category)", in: vc.view) as? UIControl, category)
                control.sendActions(for: .touchUpInside)
                vc.view.layoutIfNeeded()
                union.formUnion(rowIdentifiers(vc))
            }
            XCTAssertEqual(union, Set(phoneRows), "iPad categories must reach every iPhone row")
        }
    }

    /// F2b round 2 (review-round-01): at AX3 the root read "Appearanc / e". On a compact width the rows give the
    /// badge's room to the title at accessibility sizes, and a word that still cannot fit is hyphenated.
    func testRootRowTitlesKeepWordsWholeAtAX3() async throws {
        let root = await makeRoot(theme: .appLight)
        HostRender.host(root, size: CGSize(width: 393, height: 6000), theme: .light,
                        contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let table = try XCTUnwrap(descendants(of: root.view).compactMap { $0 as? UITableView }.first)
        table.layoutIfNeeded()
        var seen: [String] = []
        for cell in table.visibleCells {
            let label = try XCTUnwrap(cell.textLabel)
            let text = try XCTUnwrap(label.text)
            seen.append(text)
            let style = label.attributedText?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            XCTAssertEqual(style?.hyphenationFactor, 1, text)
            guard ["Appearance", "Home layout", "Terminal", "Security", "SSH Keys", "Voice input"].contains(text) else { continue }
            let longest = text.split(separator: " ").map {
                (String($0) as NSString).size(withAttributes: [.font: label.font as Any]).width
            }.max() ?? 0
            XCTAssertLessThanOrEqual(longest, label.bounds.width + 0.5, "\(text): the longest word fits one line")
        }
        XCTAssertTrue(seen.contains("Appearance"), "\(seen)")

        let regular = await makeRoot(theme: .appLight)
        HostRender.host(regular, size: HostRender.Device.iPhone.size, theme: .light)
        let regularTable = try XCTUnwrap(descendants(of: regular.view).compactMap { $0 as? UITableView }.first)
        XCTAssertNotNil(regularTable.visibleCells.first?.imageView?.image, "the badge stays at the standard sizes")
    }

    // MARK: Tier-A renders (iPhone + iPad 1366x1024/834x1194 x appLight/appDark x default/AX3)

    func testHostRendersR5aSettingsAndProMatrix() async throws {
        let devices: [(String, CGSize)] = [
            ("iphone", HostRender.Device.iPhone.size),
            ("ipad-landscape-1366x1024", CGSize(width: 1366, height: 1024)),
            ("ipad-portrait-834x1194", CGSize(width: 834, height: 1194)),
        ]
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("light", .appLight, .light),
            ("dark", .appDark, .dark),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        var written = 0
        for (device, size) in devices {
            for (themeName, theme, hostTheme) in themes {
                for (categoryName, category) in categories {
                    let root = await makeRoot(theme: theme)
                    HostRender.host(root, size: size, theme: hostTheme, contentSizeCategory: category)
                    let shouldSplit = size.width >= 700
                        && !(category.isAccessibilityCategory && size.width < 1000)
                    if shouldSplit {
                        XCTAssertNotNil(find("settings.sidebar", in: root.view), "\(device) split missing")
                    } else if let sidebar = find("settings.sidebar", in: root.view) {
                        XCTAssertTrue(sidebar.isHidden, "\(device) sidebar should be hidden")
                    }
                    let settingsPNG = try HostRender.png(
                        of: root, size: size, theme: hostTheme, contentSizeCategory: category)
                    XCTAssertGreaterThan(settingsPNG.count, 5000, "settings \(device) \(themeName) \(categoryName)")
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(
                            settingsPNG, name: "r5a-settings-\(device)-\(themeName)-\(categoryName)", to: directory)
                        written += 1
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 12) }
    }
}
#endif
