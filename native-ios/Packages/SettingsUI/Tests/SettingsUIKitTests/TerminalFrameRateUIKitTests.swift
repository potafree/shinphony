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
final class TerminalFrameRateUIKitTests: XCTestCase {
    static let fontDirectory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TerminalRenderer/Sources/TerminalRenderer/Fonts/Resources")

    private func makeAppearance() async -> TerminalAppearanceSettingsModel {
        let model = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())), applier: nil)
        await model.load()
        return model
    }

    private func makeFrameRate(_ backend: InMemoryDefaultsBackend = InMemoryDefaultsBackend()) async
        -> TerminalFrameRateSettingsModel
    {
        let model = TerminalFrameRateSettingsModel(
            store: DefaultsTerminalFrameRateStore(store: DefaultsStore(backend: backend)))
        await model.load()
        return model
    }

    private func provider() -> TerminalFontProvider {
        TerminalFontProvider(fontDirectory: Self.fontDirectory)
    }

    private func page(_ appearance: TerminalAppearanceSettingsModel, _ frameRate: TerminalFrameRateSettingsModel?,
                      theme: ShinTheme = .shinphonyDark) -> TerminalSettingsViewController {
        TerminalSettingsViewController(theme: theme, model: appearance, fonts: provider(), frameRateModel: frameRate)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    func testFrameRateSectionAppearsOnlyWithTheModelAndShowsTheCurrentValue() async throws {
        let appearance = await makeAppearance()
        let without = page(appearance, nil)
        without.loadViewIfNeeded()
        XCTAssertNil(without.performanceSectionIndex)
        XCTAssertEqual(without.numberOfSections(in: without.tableView), 2)

        let frameRate = await makeFrameRate()
        let vc = page(appearance, frameRate)
        vc.loadViewIfNeeded()
        let section = try XCTUnwrap(vc.performanceSectionIndex)
        XCTAssertEqual(vc.tableView(vc.tableView, numberOfRowsInSection: section), 1)
        let cell = vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: section))
        XCTAssertEqual(cell.accessibilityIdentifier, "settings.terminal.frameRate")
        XCTAssertEqual(cell.textLabel?.text, "Frame rate")
        XCTAssertEqual(cell.detailTextLabel?.text, "Auto")
    }

    func testTappingFrameRatePushesThePickerAndSelectionPersists() async throws {
        let appearance = await makeAppearance()
        let frameRate = await makeFrameRate()
        let vc = page(appearance, frameRate)
        let nav = hostedNav(vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.loadViewIfNeeded()

        let section = try XCTUnwrap(vc.performanceSectionIndex)
        vc.tableView(vc.tableView, didSelectRowAt: IndexPath(row: 0, section: section))
        let picker = try XCTUnwrap(nav.topViewController as? TerminalFrameRatePickerViewController)
        picker.loadViewIfNeeded()
        XCTAssertEqual(picker.tableView(picker.tableView, numberOfRowsInSection: 0), TerminalFrameRateSetting.allCases.count)
        for (row, setting) in TerminalFrameRateSetting.allCases.enumerated() {
            let config = picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: row, section: 0))
                .contentConfiguration as? UIListContentConfiguration
            XCTAssertEqual(config?.text, setting.label)
            XCTAssertEqual(config?.secondaryText, setting.detail)
        }
        picker.selectRow(at: 1)
        XCTAssertEqual(frameRate.current, .fps60)
        XCTAssertEqual(picker.tableView(picker.tableView, cellForRowAt: IndexPath(row: 1, section: 0)).accessoryType, .checkmark)
    }

    func testRendersDarkLight() async throws {
        var written = 0
        func render(_ name: String, _ theme: ShinTheme, _ host: HostRender.Theme) async throws {
            let appearance = await makeAppearance()
            let frameRate = await makeFrameRate()
            _ = frameRate.select(.fps120)
            let vc = page(appearance, frameRate, theme: theme)
            let nav = hostedNav(vc)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: host)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: host, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: name, to: directory)
                written += 1
            }
        }

        try await render("w1-keepalive-terminal-fps-dark", .appDark, .dark)
        try await render("w1-keepalive-terminal-fps-light", .appLight, .light)
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
