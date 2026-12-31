import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// #721: Settings ▸ Terminal ▸ Colors.
@MainActor
final class TerminalPaletteUIKitTests: XCTestCase {
    private func makeModel(_ backend: InMemoryDefaultsBackend = InMemoryDefaultsBackend())
        async -> (TerminalAppearanceSettingsModel, FakeTerminalApplier)
    {
        let applier = FakeTerminalApplier()
        let model = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)), applier: nil)
        await model.load()
        model.applier = applier
        return (model, applier)
    }

    private func checkmarks(_ picker: TerminalPalettePickerViewController) -> [Int] {
        (0 ..< picker.tableView.numberOfRows(inSection: 0)).filter {
            picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: $0, section: 0)).accessoryType == .checkmark
        }
    }

    func testTheColorsPageListsTwelveRowsWithOneCheckmarkAndPersistsATap() async throws {
        let backend = InMemoryDefaultsBackend()
        let (model, applier) = await makeModel(backend)
        let picker = TerminalPalettePickerViewController(theme: .appDark, model: model)
        HostRender.host(picker, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(picker.title, "Colors")
        XCTAssertEqual(picker.tableView.numberOfSections, 1)
        XCTAssertEqual(picker.tableView.numberOfRows(inSection: 0), 12)
        let names = (0 ..< 12).map {
            picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: $0, section: 0)).accessibilityLabel ?? ""
        }
        XCTAssertEqual(names.first, "Automatic, selected")
        XCTAssertEqual(names.dropFirst().map { $0 }, [
            "Shinphony Dark", "Nord", "Solarized Dark", "Solarized Light", "Dracula", "One Dark", "Gruvbox Dark",
            "Tokyo Night", "Catppuccin Mocha", "Catppuccin Latte", "GitHub Light",
        ])
        XCTAssertEqual(checkmarks(picker), [0])

        let nord = try XCTUnwrap(TerminalPalettePickerModel.choices.firstIndex(of: .nord))
        picker.selectRow(at: nord)
        picker.selectRow(at: nord)
        XCTAssertEqual(applier.applied.map(\.palette), [.nord], "the applier hears the choice once")
        XCTAssertEqual(checkmarks(picker), [nord])
        await model.flush()
        let reread = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)))
        await reread.load()
        XCTAssertEqual(reread.current.palette, .nord, "the choice persists")
    }

    func testEachRowCarriesAPreviewStripInItsOwnColours() async throws {
        let (model, _) = await makeModel()
        let picker = TerminalPalettePickerViewController(theme: .appLight, model: model)
        HostRender.host(picker, size: HostRender.Device.iPhone.size, theme: .light)
        for (row, choice) in TerminalPalettePickerModel.choices.enumerated() {
            let cell = picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: row, section: 0))
            let strip = try XCTUnwrap(cell.contentView.firstSubview(of: TerminalPaletteSwatchView.self), choice.rawValue)
            let palette = choice.terminalPalette(dark: false)
            XCTAssertEqual(strip.palette, palette, choice.rawValue)
            XCTAssertEqual(strip.dotColors, Array(palette.ansi[1 ... 6]), choice.rawValue)
        }
    }

    func testTheTerminalPageShowsTheColorsRowAndPushesThePicker() async throws {
        let (model, _) = await makeModel()
        model.setPalette(.dracula)
        let page = TerminalSettingsViewController(
            theme: .appDark, model: model, fonts: TerminalFontProvider(fontDirectory: nil))
        let nav = UINavigationController(rootViewController: page)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        let text = TerminalSettingsViewController.Section.text.rawValue
        let colors = page.tableView(page.tableView, cellForRowAt: IndexPath(row: 1, section: text))
        XCTAssertEqual(colors.textLabel?.text, "Colors")
        XCTAssertEqual(colors.detailTextLabel?.text, "Dracula")
        XCTAssertEqual(colors.accessoryType, .disclosureIndicator)
        page.tableView(page.tableView, didSelectRowAt: IndexPath(row: 1, section: text))
        XCTAssertTrue(nav.topViewController is TerminalPalettePickerViewController)
    }

    func testThePreviewDrawsTheChosenPalette() async {
        let (model, _) = await makeModel()
        let page = TerminalSettingsViewController(theme: .appDark, model: model, fonts: TerminalFontProvider(fontDirectory: nil))
        HostRender.host(page, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(page.preview.palette, ShinAppAppearance.dark.defaultTerminal, "Automatic in Dark")
        model.setPalette(.gruvboxDark)
        XCTAssertEqual(page.preview.palette, ShinTerminalPaletteID.gruvboxDark.palette)
        XCTAssertEqual(page.preview.backgroundColor, ShinTerminalPaletteID.gruvboxDark.palette.background.uiColor)
    }

    /// F2b round 2 (review-round-01): "Text" / "Cursor" were the system's header labels, near-black on the dark
    /// page. Titled sections of every Settings list page now use the themed grouped header, which also scales.
    func testTerminalSectionHeadersUseTheThemeAndScale() async throws {
        func headers(_ category: UIContentSizeCategory) async throws -> [UILabel] {
            let (model, _) = await makeModel()
            let page = TerminalSettingsViewController(
                theme: .appDark, model: model, fonts: TerminalFontProvider(fontDirectory: TerminalSettingsUIKitTests.fontDirectory))
            HostRender.host(page, size: CGSize(width: 393, height: 3000), theme: .dark, contentSizeCategory: category)
            page.tableView.layoutIfNeeded()
            func labels(_ view: UIView) -> [UILabel] {
                view.subviews.flatMap { (($0 as? UILabel).map { [$0] } ?? []) + labels($0) }
            }
            return labels(page.tableView).filter { ["Text", "Cursor"].contains($0.text ?? "") && !$0.isHidden && $0.alpha > 0 }
        }
        let regular = try await headers(.large)
        XCTAssertEqual(regular.compactMap(\.text).sorted(), ["Cursor", "Text"], "one label per header")
        for label in regular {
            XCTAssertEqual(label.textColor, ShinTheme.appDark.textSecondary.uiColor, label.text ?? "")
        }
        let large = try await headers(.accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(large.count, 2)
        XCTAssertGreaterThan(try XCTUnwrap(large.first).font.pointSize, try XCTUnwrap(regular.first).font.pointSize + 4)
    }

    /// Tier A evidence (#721): the Terminal page and the Colors page, iPhone, Light and Dark App appearance, with
    /// Nord chosen. Written as `r721-*` when HOSTRENDER_OUT is set.
    func testHostRendersTheTerminalAndColorsPages() async throws {
        var written = 0
        for (name, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                    ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            let (model, _) = await makeModel()
            model.setPalette(.nord)
            let fonts = TerminalFontProvider(fontDirectory: TerminalSettingsUIKitTests.fontDirectory)
            let scenes: [(String, UIViewController)] = [
                ("r721-terminal-iphone-\(name)",
                 UINavigationController(rootViewController: TerminalSettingsViewController(theme: theme, model: model, fonts: fonts))),
                ("r721-colors-iphone-\(name)",
                 UINavigationController(rootViewController: TerminalPalettePickerViewController(theme: theme, model: model))),
            ]
            for (scene, vc) in scenes {
                let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: .large)
                XCTAssertGreaterThan(data.count, 3000, scene)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(data, name: scene, to: directory)
                    written += 1
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 4) }
    }
}

extension UIView {
    func firstSubview<T: UIView>(of type: T.Type) -> T? {
        for view in subviews {
            if let match = view as? T { return match }
            if let match = view.firstSubview(of: type) { return match }
        }
        return nil
    }
}
#endif
