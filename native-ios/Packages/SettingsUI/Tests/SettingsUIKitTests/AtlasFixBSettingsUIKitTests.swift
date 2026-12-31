#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinL10n
import ShinModels
import ShinStore
import UIKit
import XCTest
@testable import SettingsUI

@MainActor
final class AtlasFixBSettingsUIKitTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func appearanceModel() async -> AppearanceSettingsModel {
        let model = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await model.load()
        return model
    }

    func testP1_1_VoiceSaveHasExplicitDisabledTitleAttributes() async throws {
        let store = UIKitVoiceSettingsStore()
        let model = VoiceSettingsModel(
            settingsStore: store, secretStore: UIKitVoiceSecretStore(), allowAdvanced: { true })
        let theme = ShinTheme.appDark
        let vc = VoiceSettingsViewController(theme: theme, model: model)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let attrs = try XCTUnwrap(vc.saveButton.titleTextAttributes(for: .disabled))
        XCTAssertEqual(attrs[.foregroundColor] as? UIColor, theme.text.withAlpha(0.42).uiColor)
    }

    func testP1_2_PhoneSettingsTitleFollowsIdiom() {
        XCTAssertEqual(PhoneSettingsViewController.title(for: UITraitCollection(userInterfaceIdiom: .pad)), "iPad")
        XCTAssertEqual(PhoneSettingsViewController.title(for: UITraitCollection(userInterfaceIdiom: .phone)), "Phone")
    }

    func testP1_3_RunningWithoutSnapshotShowsWaitingNotLive() throws {
        let poller = HostMonitorPoller(
            target: ServerInfoTarget(id: "prod", name: "Production", address: "example@example.invalid"),
            collector: P1_3Collector(), clock: P1_3Clock())
        let vc = HostMonitorViewController(theme: .appDark, poller: poller, liveModel: nil, copyText: { _ in })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        poller.start()
        XCTAssertEqual(poller.state, .running)
        vc.apply(snapshot: nil)
        let label = try XCTUnwrap(vc.navigationItem.leftBarButtonItem?.customView as? UILabel
            ?? vc.navigationItem.rightBarButtonItem?.customView as? UILabel)
        XCTAssertEqual(label.accessibilityLabel, L10n.Settings.HostMonitor.waiting)
        XCTAssertNotEqual(label.accessibilityLabel, L10n.Settings.HostMonitor.live)
    }

    func testP1_3_ShowPendingClearsSparklineAndBars() {
        let cards = HostMonitorCardsView(theme: .appDark)
        cards.cpuCard.sparkline?.update(samples: [10, 20, 30], ink: UIColor.white)
        cards.memoryCard.bar?.update(fraction: 0.69, ink: UIColor.white)
        cards.diskCard.bar?.update(fraction: 0.69, ink: UIColor.white)
        cards.showPending()
        XCTAssertEqual(cards.cpuSamples, [])
        XCTAssertEqual(cards.cpuCard.sparkline?.samples, [])
        XCTAssertEqual(cards.memoryCard.bar?.fraction ?? 1, 0, accuracy: 0.001)
        XCTAssertEqual(cards.diskCard.bar?.fraction ?? 1, 0, accuracy: 0.001)
    }

    func testP1_6_RegularSplitGeneralShowsVersionFooter() async throws {
        let root = SettingsRootViewController(
            theme: .appDark, model: await appearanceModel(), appVersion: "1.3.0", appBuild: "229")
        let nav = UINavigationController(rootViewController: root)
        HostRender.host(nav, size: HostRender.Device.iPad.size, theme: .dark)
        nav.view.layoutIfNeeded()
        XCTAssertTrue(root.isRegularSplit)
        XCTAssertEqual(root.selectedCategory, .general)
        XCTAssertEqual(
            root.tableView(root.tableView, titleForFooterInSection: 0), L10n.Settings.versionFooter("1.3.0", "229"))
    }
}

private final class P1_3Collector: HostMonitorCollecting {
    func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
        try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000)
        throw CancellationError()
    }
}

private struct P1_3Clock: HostMonitorClock {
    func sleep(seconds: Double) async throws { try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000) }
}
#endif
