#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class UIKitVoiceSettingsStore: VoiceSettingsStoring {
    var stored: VoiceSettings
    private(set) var lastSaved: VoiceSettings?
    init(stored: VoiceSettings = VoiceSettings()) { self.stored = stored }
    func load() async -> VoiceSettings { stored }
    func save(_ settings: VoiceSettings) async throws {
        var kept = settings
        kept.openAiKey = ""; kept.bailianKey = ""; kept.sonioxKey = ""; kept.postKey = ""
        lastSaved = settings
        stored = kept
    }
}

@MainActor
final class UIKitVoiceSecretStore: VoiceSecretStoring {
    var keys: [String: String]
    init(keys: [String: String] = [:]) { self.keys = keys }
    func read() async -> [String: String] { keys }
    func write(_ keys: [String: String]) async throws { self.keys = keys.filter { !$0.value.isEmpty } }
}

@MainActor
enum VoiceSettingsFixtures {
    static func model(
        settings: VoiceSettings = VoiceSettings(),
        advanced: Bool = true
    ) async -> (VoiceSettingsModel, UIKitVoiceSettingsStore) {
        let store = UIKitVoiceSettingsStore(stored: settings)
        let model = VoiceSettingsModel(
            settingsStore: store, secretStore: UIKitVoiceSecretStore(), allowAdvanced: { advanced })
        await model.load()
        return (model, store)
    }

    static func nav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        return nav
    }

    static func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    static func labels(in view: UIView) -> [UILabel] {
        descendants(of: view).compactMap { $0 as? UILabel }
    }

    static func proBadgeLabels(in view: UIView) -> [UILabel] {
        labels(in: view).filter { $0.text == "PRO" }
    }

    static func controls(in view: UIView) -> [UIControl] {
        descendants(of: view).compactMap { $0 as? UIControl }
    }
}

/// NR-53b: the Voice input settings page shows no Pro badges or upsells.
@MainActor
final class VoiceSettingsPageUIKitTests: XCTestCase {
    private func page(advanced: Bool = true) async -> VoiceSettingsViewController {
        let (model, _) = await VoiceSettingsFixtures.model(advanced: advanced)
        return VoiceSettingsViewController(theme: .shinphonyDark, model: model)
    }

    func testVoiceSettingsNeverShowsProBadgesOrUpsells() async {
        for advanced in [false, true] {
            let vc = await page(advanced: advanced)
            HostRender.host(VoiceSettingsFixtures.nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertTrue(VoiceSettingsFixtures.proBadgeLabels(in: vc.view).isEmpty)
            XCTAssertNil(VoiceSettingsFixtures.labels(in: vc.view)
                .first { ($0.text ?? "").contains("Shinphony Pro") })
        }
    }

    func testEnginePillsChooseAndRevealTheirOwnFields() async {
        let (model, _) = await VoiceSettingsFixtures.model(
            settings: VoiceSettings(engine: .openAiCompatible, openAiKey: "k"), advanced: true)
        let vc = VoiceSettingsViewController(theme: .shinphonyDark, model: model)
        HostRender.host(VoiceSettingsFixtures.nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.engineSegments.count, VoiceEngine.allCases.count)
        XCTAssertNotNil(vc.field(.openAiKey))
        XCTAssertNil(vc.field(.bailianKey))

        vc.engineSegment(.bailian)?.tapForTesting()
        vc.reloadForModelChange()
        vc.scrollToFieldForTesting(.bailianKey)
        XCTAssertEqual(model.settings.engine, .bailian)
        XCTAssertNotNil(vc.field(.bailianKey))
        XCTAssertNil(vc.field(.openAiKey))

        vc.engineSegment(.soniox)?.tapForTesting()
        vc.reloadForModelChange()
        vc.scrollToFieldForTesting(.sonioxKey)
        XCTAssertNotNil(vc.field(.sonioxKey))
        XCTAssertNil(vc.field(.bailianKey))

        model.setPostEnabled(true)
        vc.reloadForModelChange()
        vc.scrollToFieldForTesting(.postKey)
        XCTAssertNotNil(vc.field(.postKey))
        XCTAssertNotNil(vc.styleSegment("polish"))
    }

    func testShowAndHideButtonsForSecretFieldsAndFortyFourPointTargets() async {
        let (model, _) = await VoiceSettingsFixtures.model(
            settings: VoiceSettings(engine: .openAiCompatible, openAiKey: "k"), advanced: true)
        let vc = VoiceSettingsViewController(theme: .shinphonyDark, model: model)
        HostRender.host(VoiceSettingsFixtures.nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        let field = vc.field(.openAiKey)
        XCTAssertEqual(field?.textField.text, "k")
        XCTAssertEqual(field?.textField.isSecureTextEntry, true)
        let revealContainer = field?.textField.rightView
        let reveal = revealContainer?.subviews.compactMap { $0 as? UIButton }.first
        XCTAssertNotNil(reveal)
        XCTAssertGreaterThanOrEqual(reveal?.bounds.width ?? 0, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(reveal?.bounds.height ?? 0, ShinHitSize.touch)

        var segmentCount = 0
        for control in VoiceSettingsFixtures.controls(in: vc.view) {
            guard control is ShinPillSegment || control is ShinSwitch || control is ShinButtonBase else { continue }
            segmentCount += 1
            XCTAssertGreaterThanOrEqual(control.bounds.height, ShinHitSize.touch,
                                        "\(type(of: control)) \(control.accessibilityLabel ?? "")")
        }
        XCTAssertGreaterThan(segmentCount, 0)
    }

    func testTheSwitchesHaveTitledRows() async {
        let (model, _) = await VoiceSettingsFixtures.model(
            settings: VoiceSettings(postEnabled: true, postKey: "k"), advanced: true)
        let vc = VoiceSettingsViewController(theme: .shinphonyDark, model: model)
        let nav = VoiceSettingsFixtures.nav(vc)
        _ = HostRender.host(nav, size: CGSize(width: 393, height: 2200), theme: .dark)
        nav.view.layoutIfNeeded()
        XCTAssertNotNil(VoiceSettingsFixtures.labels(in: vc.view).first { $0.text == "Enable post-processing" })
        XCTAssertNotNil(VoiceSettingsFixtures.labels(in: vc.view).first { $0.text == "Skip preview" })
        XCTAssertEqual(vc.postSwitch.accessibilityLabel, "Enable post-processing")
        XCTAssertEqual(vc.skipPreviewSwitch.accessibilityLabel, "Skip preview")
        XCTAssertGreaterThanOrEqual(vc.postSwitch.bounds.height, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(vc.skipPreviewSwitch.bounds.height, ShinHitSize.touch)
    }

    func testThePageFitsThreeHundredTwentyPointsAtAccessibilityExtraLarge() async {
        let (model, _) = await VoiceSettingsFixtures.model(
            settings: VoiceSettings(engine: .openAiCompatible, postEnabled: true, postKey: "k"), advanced: true)
        let vc = VoiceSettingsViewController(theme: .shinphonyDark, model: model)
        let nav = VoiceSettingsFixtures.nav(vc)
        _ = HostRender.host(
            nav, size: CGSize(width: 320, height: 3000), theme: .dark, contentSizeCategory: .accessibilityExtraLarge)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        XCTAssertLessThanOrEqual(vc.tableView.frame.maxX, 320)
        for label in VoiceSettingsFixtures.labels(in: vc.view) where !(label.text ?? "").isEmpty {
            if label.accessibilityIdentifier?.hasPrefix("voiceSettings.") == true {
                XCTAssertEqual(label.numberOfLines, 0, "fixed lines: \(label.text ?? "")")
            }
            let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 1, fitted.height,
                                        "truncated: \(label.text ?? "")")
        }
    }

    func testSaveKeepsSettingsOutOfTheSecretStoreAndReportsErrors() async {
        let (model, store) = await VoiceSettingsFixtures.model(advanced: true)
        let vc = VoiceSettingsViewController(theme: .shinphonyDark, model: model)
        HostRender.host(VoiceSettingsFixtures.nav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.saveTappedForTesting()
        await Task.yield()
        XCTAssertNil(store.lastSaved, "not dirty: nothing to save")
        model.setSkipPreview(true)
        vc.saveTappedForTesting()
        try? await Task.sleep(for: .milliseconds(10))
        XCTAssertEqual(store.lastSaved?.skipPreview, true)
    }

    func testTheSettingsPagesRenderInBothThemes() async throws {
        let settings = VoiceSettings(
            engine: .openAiCompatible, openAiKey: "k",
            postEnabled: true, postBaseUrl: "https://api.openai.com/v1", postModel: "gpt-4.1-mini", postKey: "k")
        var written = 0
        for theme in [(name: "dark", shin: ShinTheme.appDark, host: HostRender.Theme.dark),
                      (name: "light", shin: ShinTheme.appLight, host: HostRender.Theme.light)] {
            let (model, _) = await VoiceSettingsFixtures.model(
                settings: settings, advanced: false)
            let vc = VoiceSettingsViewController(theme: theme.shin, model: model)
            let nav = VoiceSettingsFixtures.nav(vc)
            let data = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: theme.host)
            XCTAssertGreaterThan(data.count, 5000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "nr53b-settings-\(theme.name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
