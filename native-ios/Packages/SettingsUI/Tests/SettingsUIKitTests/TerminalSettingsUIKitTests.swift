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
final class FakeTerminalApplier: TerminalAppearanceApplying {
    private(set) var applied: [TerminalAppearance] = []
    private(set) var prepared: [[TerminalAppearance]] = []
    func applyTerminalAppearance(_ appearance: TerminalAppearance) { applied.append(appearance) }
    func prepareTerminalAppearances(_ appearances: [TerminalAppearance]) { prepared.append(appearances) }
}

@MainActor
final class TerminalSettingsUIKitTests: XCTestCase {
    static let fontDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TerminalRenderer/Sources/TerminalRenderer/Fonts/Resources")

    private func makeModel(_ appearance: TerminalAppearance? = nil) async -> (TerminalAppearanceSettingsModel, FakeTerminalApplier) {
        let applier = FakeTerminalApplier()
        let model = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())), applier: nil)
        await model.load()
        if let appearance { model.select(appearance) }
        model.applier = applier
        return (model, applier)
    }

    private func provider() -> TerminalFontProvider {
        TerminalFontProvider(fontDirectory: Self.fontDirectory)
    }

    private func page(_ model: TerminalAppearanceSettingsModel, theme: ShinTheme = .shinphonyDark) -> TerminalSettingsViewController {
        TerminalSettingsViewController(theme: theme, model: model, fonts: provider())
    }

    func testTerminalRowOnRootPushesTheTerminalPage() async {
        let (terminal, _) = await makeModel()
        let appearance = AppearanceSettingsModel(store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let root = SettingsRootViewController(theme: .shinphonyDark, model: appearance, appVersion: "1", appBuild: "1",
                                              terminal: terminal, terminalFonts: provider())
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        root.tableView(root.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        XCTAssertTrue(nav.topViewController is TerminalSettingsViewController)
        nav.topViewController?.loadViewIfNeeded()
        XCTAssertEqual(nav.topViewController?.title, "Terminal")
        XCTAssertEqual(root.terminalValueText, "JetBrains Mono, 13 pt")
    }

    func testFontPickerListsExactlyTheBundledFontsInTheirOwnFace() async throws {
        let (model, applier) = await makeModel()
        let picker = TerminalFontPickerViewController(theme: .shinphonyDark, model: model, fonts: provider())
        HostRender.host(picker, size: HostRender.Device.iPhone.size, theme: .dark)
        let bundled = try FileManager.default.contentsOfDirectory(atPath: Self.fontDirectory.path)
            .filter { $0.hasSuffix(".ttf") }.map { String($0.dropLast(4)) }
        XCTAssertEqual(picker.tableView.numberOfRows(inSection: 0), bundled.count)
        var families: [String] = []
        for row in 0 ..< bundled.count {
            let cell = picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: row, section: 0))
            let font = TerminalFontPickerModel.fonts[row]
            XCTAssertEqual(cell.textLabel?.text, font.displayName)
            XCTAssertEqual(cell.detailTextLabel?.text, TerminalFontPickerModel.sampleLine)
            let face = try XCTUnwrap(cell.textLabel?.font)
            XCTAssertTrue(face.familyName.hasPrefix(font.displayName.replacingOccurrences(of: " ", with: "")) ||
                          face.familyName.hasPrefix(font.displayName), "\(font.displayName) drawn in \(face.familyName)")
            XCTAssertEqual(cell.detailTextLabel?.font.familyName, face.familyName)
            XCTAssertEqual(cell.accessoryType, font == .jetBrainsMono ? .checkmark : .none)
            families.append(face.familyName)
        }
        XCTAssertEqual(Set(families).count, bundled.count, "every row in a different face: \(families)")
        XCTAssertEqual(Set(bundled), Set(TerminalFontPickerModel.fonts.map(\.resourceName)))
        picker.selectRow(at: 3)
        picker.selectRow(at: 3)
        XCTAssertEqual(applier.applied.map(\.fontFamily), [.firaCode])
    }

    func testOpeningTheFontPickerPreparesEveryFontAtTheCurrentSize() async {
        let (model, applier) = await makeModel(TerminalAppearance(fontSize: 16))
        let picker = TerminalFontPickerViewController(theme: .shinphonyDark, model: model, fonts: provider())
        HostRender.host(picker, size: HostRender.Device.iPhone.size, theme: .dark)
        picker.beginAppearanceTransition(true, animated: false)
        picker.endAppearanceTransition()
        XCTAssertEqual(applier.prepared.count, 1)
        XCTAssertEqual(applier.prepared.first?.map(\.fontFamily), TerminalFontPickerModel.fonts)
        XCTAssertEqual(Set(applier.prepared.first?.map(\.fontSize) ?? []), [16])
        XCTAssertTrue(applier.applied.isEmpty, "preparing applies nothing")
    }

    func testPreviewFollowsSizeAndFontChanges() async {
        let (model, applier) = await makeModel()
        let vc = page(model)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let before = vc.preview.textFont.pointSize
        let beforeHeight = vc.preview.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height
        vc.stepper.increment()
        vc.stepper.increment()
        XCTAssertEqual(vc.preview.textFont.pointSize, before + 1)
        XCTAssertEqual(vc.sizeValueText, "14 pt")
        XCTAssertGreaterThan(vc.preview.systemLayoutSizeFitting(UIView.layoutFittingCompressedSize).height, beforeHeight)
        XCTAssertEqual(applier.applied.map(\.fontSize), [13.5, 14])
        model.setFont(.hack)
        XCTAssertTrue(vc.preview.textFont.familyName.hasPrefix("Hack"), vc.preview.textFont.familyName)
        XCTAssertEqual(vc.preview.lineCount, 3)
    }

    func testCursorRowsApplyOncePerChangeAndTheBlinkRowIsVisibleAndPersists() async {
        let backend = InMemoryDefaultsBackend()
        let applier = FakeTerminalApplier()
        let model = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)), applier: nil)
        await model.load()
        model.applier = applier
        let vc = page(model)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.selectCursorStyle(.bar)
        vc.selectCursorStyle(.bar)
        XCTAssertEqual(applier.applied.map(\.cursorStyle), [.bar])
        let cursorSection = TerminalSettingsViewController.Section.cursor.rawValue
        let cursorRows = vc.tableView(vc.tableView, numberOfRowsInSection: cursorSection)
        XCTAssertEqual(cursorRows, TerminalCursorStyle.allCases.count + 1)
        let blinkCell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: cursorRows - 1, section: cursorSection))
        XCTAssertNil(blinkCell.accessoryView)
        XCTAssertTrue(vc.blinkSwitch.isDescendant(of: blinkCell.contentView))
        XCTAssertTrue(vc.blinkSwitch.switchOn, "default on")
        XCTAssertEqual(vc.preview.cursorStyle, .bar)
        let bar = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 1, section: cursorSection))
        XCTAssertEqual(bar.accessoryType, .checkmark)
        XCTAssertTrue(bar.accessibilityTraits.contains(.selected))

        vc.blinkSwitch.tapForTesting()
        XCTAssertEqual(applier.applied.map(\.cursorBlink), [true, false])
        XCTAssertFalse(model.current.cursorBlink)
        await model.flush()
        let reread = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: backend)), applier: nil)
        await reread.load()
        XCTAssertFalse(reread.current.cursorBlink, "Blink off persists")
        let again = page(reread)
        HostRender.host(again, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertFalse(again.blinkSwitch.switchOn)
    }

    private func layout(_ vc: SettingsListViewController, _ size: CGSize, _ category: UIContentSizeCategory) -> [UITableViewCell] {
        HostRender.host(vc, size: size, theme: .dark, contentSizeCategory: category)
        vc.tableView.reloadData()
        vc.tableView.layoutIfNeeded()
        return vc.tableView.visibleCells.sorted { $0.frame.minY < $1.frame.minY }
    }

    private func assertNotTruncated(_ cells: [UITableViewCell], file: StaticString = #filePath, line: UInt = #line) {
        for cell in cells {
            for label in [cell.textLabel, cell.detailTextLabel].compactMap({ $0 }) where !(label.text ?? "").isEmpty {
                guard label.bounds.width > 0 else { continue }
                let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
                XCTAssertGreaterThanOrEqual(label.bounds.height + 1, fitted.height, "truncated: \(label.text ?? "")", file: file, line: line)
            }
        }
    }

    func testAX5TerminalRowsGrowAndLabelsAreNotTruncated() async {
        let (model, _) = await makeModel()
        let large = layout(page(model), HostRender.Device.iPhone.size, .large)
        let axVC = page(model)
        let ax5 = layout(axVC, HostRender.Device.iPhone.size, .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(ax5.first?.frame.height ?? 0, large.first?.frame.height ?? 0, "Font row grows")
        assertNotTruncated(ax5)
        let pickerLarge = layout(TerminalFontPickerViewController(theme: .shinphonyDark, model: model, fonts: provider()),
                                 HostRender.Device.iPhone.size, .large)
        let picker = TerminalFontPickerViewController(theme: .shinphonyDark, model: model, fonts: provider())
        let pickerAX5 = layout(picker, HostRender.Device.iPhone.size, .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(pickerAX5.first?.frame.height ?? 0, pickerLarge.first?.frame.height ?? 0)
        assertNotTruncated(pickerAX5)
    }

    func testCompact320AtDoubleTextKeepsRowsAnd44ptStepper() async {
        let (model, _) = await makeModel()
        let vc = page(model)
        let cells = layout(vc, CGSize(width: 320, height: 700), .accessibilityMedium)
        XCTAssertEqual(vc.tableView.numberOfSections, 2)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 0), 4, "Font, Colors, Size, Preview")
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: 1), 4)
        XCTAssertGreaterThanOrEqual(vc.stepper.decrementButton.bounds.height, 44)
        XCTAssertGreaterThanOrEqual(vc.stepper.incrementButton.bounds.width, 44)
        let stepperFrame = vc.stepper.convert(vc.stepper.bounds, to: vc.view)
        XCTAssertLessThanOrEqual(stepperFrame.maxX, 320, "stepper stays on screen")
        assertNotTruncated(cells)
    }

    func testHostRendersEightScenes() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [("dark", .appDark, .dark), ("light", .appLight, .light)]
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ size: CGSize, _ host: HostRender.Theme, _ theme: ShinTheme) throws {
            let data = try HostRender.png(of: vc, size: size, theme: host, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            try Self.assertCornerIsCanvas(data, theme: theme)
            if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
        }
        for (name, theme, host) in themes {
            let (model, _) = await makeModel()
            try render("nr69b-terminal-appearance-iphone-\(name)", page(model, theme: theme), HostRender.Device.iPhone.size, host, theme)
            try render("nr69b-font-picker-iphone-\(name)",
                       TerminalFontPickerViewController(theme: theme, model: model, fonts: provider()),
                       HostRender.Device.iPhone.size, host, theme)
            try render("nr69b-terminal-appearance-ipad-\(name)", page(model, theme: theme), HostRender.Device.iPad.size, host, theme)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 6) }
    }

    func testTheKeyBarRowShowsOnlyWhenTheAppCanOpenTheEditorAndOpensIt() async throws {
        let (plain, _) = await makeModel()
        let without = page(plain)
        without.loadViewIfNeeded()
        XCTAssertEqual(without.numberOfSections(in: without.tableView), 2, "no hook, no row")

        let (terminal, _) = await makeModel()
        let appearance = AppearanceSettingsModel(store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        let root = SettingsRootViewController(theme: .shinphonyDark, model: appearance, appVersion: "1", appBuild: "1",
                                              terminal: terminal, terminalFonts: provider())
        var opened: [UIViewController] = []
        root.onCustomizeKeyBar = { opened.append($0) }
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        root.tableView(root.tableView, didSelectRowAt: IndexPath(row: 1, section: 0))
        let settings = try XCTUnwrap(nav.topViewController as? TerminalSettingsViewController)
        settings.loadViewIfNeeded()
        let section = TerminalSettingsViewController.Section.keyBar.rawValue
        XCTAssertEqual(settings.numberOfSections(in: settings.tableView), 3)
        let cell = settings.tableView(settings.tableView, cellForRowAt: IndexPath(row: 0, section: section))
        XCTAssertEqual(cell.textLabel?.text, "Key Bar")
        XCTAssertEqual(cell.accessoryType, .disclosureIndicator)
        settings.tableView(settings.tableView, didSelectRowAt: IndexPath(row: 0, section: section))
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(opened.first === settings)

        let (shown, _) = await makeModel()
        let rendered = page(shown)
        rendered.onCustomizeKeyBar = { _ in }
        let data = try HostRender.png(of: rendered, size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
        XCTAssertGreaterThan(data.count, 3000)
        try Self.assertCornerIsCanvas(data, theme: .shinphonyDark)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: "nr98-terminal-settings-keybar-iphone-dark", to: directory)
        }
    }

    func testHostRendersTheTerminalPageWithTheBlinkRow() async throws {
        var written = 0
        for (name, theme, host) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                    ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            let (model, _) = await makeModel()
            let vc = page(model, theme: theme)
            let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            try Self.assertCornerIsCanvas(data, theme: theme)
            let rows = vc.tableView.numberOfRows(inSection: TerminalSettingsViewController.Section.cursor.rawValue)
            let last = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: rows - 1, section: TerminalSettingsViewController.Section.cursor.rawValue))
            XCTAssertNil(last.accessoryView)
            XCTAssertEqual(last.accessibilityLabel, "Blink")
            XCTAssertTrue(vc.blinkSwitch.isDescendant(of: last.contentView))
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "nr22-terminal-settings-blink-iphone-\(name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }

    static func assertCornerIsCanvas(_ png: Data, theme: ShinTheme) throws {
        let cg = try XCTUnwrap(UIImage(data: png)?.cgImage)
        let data = try XCTUnwrap(cg.dataProvider?.data) as Data
        let offset = 4 * cg.bytesPerRow + 4 * 4
        let page = theme.groupedListBackground // the grouped page colour (== canvas except in App Light)
        XCTAssertEqual(Int(data[offset]), Int(page.red * 255 + 0.5), accuracy: 2)
        XCTAssertEqual(Int(data[offset + 1]), Int(page.green * 255 + 0.5), accuracy: 2)
        XCTAssertEqual(Int(data[offset + 2]), Int(page.blue * 255 + 0.5), accuracy: 2)
    }
}
#endif
