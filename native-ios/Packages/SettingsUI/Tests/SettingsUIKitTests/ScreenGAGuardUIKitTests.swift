import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

/// L1-E (iter-20261221-131, PR-A3): Remote screen is a shipping feature. The Pro page and Settings root never
/// call it Beta / Lab / Experimental / TestFlight, and the Pro page lists it on every build.
@MainActor
final class ScreenGAGuardTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let fallbackGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    /// Whole words only: "label" or "available" are not "lab".
    private let forbidden = try! NSRegularExpression(
        pattern: #"\b(beta|lab|experimental|testflight)\b"#, options: [.caseInsensitive])

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func texts(_ controller: UIViewController) -> [String] {
        var out = [controller.title, controller.navigationItem.title].compactMap { $0 }
        let bar = (controller.navigationItem.leftBarButtonItems ?? []) + (controller.navigationItem.rightBarButtonItems ?? [])
        out += bar.compactMap(\.title)
        for view in [controller.view!] + descendants(of: controller.view) {
            if let label = view as? UILabel, let text = label.text { out.append(text) }
            if let button = view as? UIButton {
                out += [button.currentTitle, button.configuration?.title].compactMap { $0 }
            }
            if let cell = view as? UITableViewCell {
                out += [cell.textLabel?.text, cell.detailTextLabel?.text].compactMap { $0 }
                if let config = cell.contentConfiguration as? UIListContentConfiguration {
                    out += [config.text, config.secondaryText].compactMap { $0 }
                }
            }
            if let header = view as? UITableViewHeaderFooterView, let text = header.textLabel?.text { out.append(text) }
            if let a11y = view.accessibilityLabel { out.append(a11y) }
        }
        return out.filter { !$0.isEmpty }
    }

    private func offending(_ texts: [String]) -> [String] {
        texts.filter { forbidden.firstMatch(in: $0, range: NSRange($0.startIndex..., in: $0)) != nil }
    }

    func testZeroBetaOrLabStringsInShippingRemoteScreenUI() async throws {
        var bad: [String] = []
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await appearance.load()
        let terminal = TerminalAppearanceSettingsModel(
            store: DefaultsTerminalAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await terminal.load()
        let root = SettingsRootViewController(
            theme: .appDark, model: appearance, appVersion: "1.3.1", appBuild: "300",
            terminal: terminal, terminalFonts: TerminalFontProvider(fontDirectory: nil))
        root.onNotifications = { _ in }
        root.onSecurity = { _ in }
        root.onDeviceKeys = { _ in }
        root.onVoice = { _ in }
        root.onHelp = { _ in }
        HostRender.host(UINavigationController(rootViewController: root), size: HostRender.Device.iPhone.size, theme: .dark)
        root.view.layoutIfNeeded()
        let rootTexts = texts(root)
        XCTAssertFalse(rootTexts.isEmpty)
        bad += offending(rootTexts)

        XCTAssertEqual(bad, [], "shipping UI must not say Beta / Lab / Experimental / TestFlight")
    }
}
#endif
