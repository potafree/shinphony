#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinL10n
import ShinModels
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

/// #906 PR 2 (criterion 2.5): the Welcome hero and the two-step pairing sheets render in zh-Hans and zh-Hant with
/// proper nouns kept, and pass the audit at Large and 320 pt AX3.
@MainActor
final class OnboardingL10nUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)

    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func allViews(_ root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews($0) }
    }

    private func texts(in view: UIView) -> [String] {
        allViews(view).flatMap { view -> [String] in
            var found: [String] = []
            if let label = view as? UILabel, let text = label.text { found.append(text) }
            if let button = view as? UIButton {
                if let title = button.configuration?.title { found.append(title) }
                if let title = button.title(for: .normal) { found.append(title) }
            }
            if let label = view.accessibilityLabel { found.append(label) }
            return found
        }
    }

    private func welcome(theme: ShinTheme = .appDark) -> OnboardingStartViewController {
        let now = self.now
        let commerce = TrialCommerceState(
            purchasesEnabled: true, hasPro: false, legacyUser: false, trialAvailable: true, trialEndsAt: nil)
        let model = OnboardingStartModel(
            prefs: MemoryOnboardingPrefs(), computers: 0, clock: { now }, commerce: { commerce })
        model.moments.markLaunch(now.addingTimeInterval(-60))
        model.refresh()
        return OnboardingStartViewController(theme: theme, model: model, callbacks: .init())
    }

    private func install() -> PairingInstallViewController {
        PairingInstallViewController(theme: .appDark, model: PairingFlowModel(), onNext: {})
    }

    private func scan() -> PairingScanViewController {
        PairingScanViewController(
            theme: .appDark, model: PairingFlowModel(), onResult: { _ in },
            onOpenSettings: {}, onPickImage: {}, onSubmitLink: { _ in })
    }

    func testWelcomeHeroAndPairingSheetsRenderInZhHansAndZhHantAndPassAX3Audit() {
        let english = welcome()
        HostRender.host(english, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(texts(in: english.view).contains("Pair a Computer"))
        XCTAssertTrue(texts(in: english.view).contains("Connect with SSH instead"))

        let expected: [(AppLanguage, String, String, String)] = [
            (.simplifiedChinese, "配对电脑", "改用 SSH 手动连接", "扫描或粘贴"),
            (.traditionalChinese, "配對電腦", "改用 SSH 手動連線", "掃描或貼上"),
        ]
        for (language, pair, ssh, scanTitle) in expected {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            let hero = welcome()
            HostRender.host(hero, size: HostRender.Device.iPhone.size, theme: .dark)
            let heroTexts = texts(in: hero.view)
            XCTAssertTrue(heroTexts.contains(pair), "\(name): \(heroTexts)")
            XCTAssertTrue(heroTexts.contains(ssh), name)
            XCTAssertFalse(heroTexts.contains("Pair a Computer"), "\(name): no English left on the hero")

            let first = install()
            HostRender.host(UINavigationController(rootViewController: first), size: HostRender.Device.iPhone.size,
                            theme: .dark)
            XCTAssertEqual(first.title, pair, name)
            XCTAssertTrue(texts(in: first.view).contains { $0.contains("Hook") }, "\(name): Hook stays Hook")
            let second = scan()
            HostRender.host(UINavigationController(rootViewController: second), size: HostRender.Device.iPhone.size,
                            theme: .dark)
            XCTAssertEqual(second.title, scanTitle, name)

            let sizes = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size]
            let categories: [UIContentSizeCategory] = [.large, .accessibilityExtraLarge]
            assertClean(AccessibilityAudit.matrix("onboarding-l10n-welcome-\(name)", sizes: sizes, categories: categories) {
                self.welcome()
            })
            assertClean(AccessibilityAudit.matrix("onboarding-l10n-install-\(name)", sizes: sizes, categories: categories) {
                UINavigationController(rootViewController: self.install())
            })
            assertClean(AccessibilityAudit.matrix("onboarding-l10n-scan-\(name)", sizes: sizes, categories: categories) {
                UINavigationController(rootViewController: self.scan())
            })
        }
    }

    /// Tier A evidence (2.7): the Welcome hero in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersOnboardingWelcomeInChinese() throws {
        var written = 0
        let variants: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
            ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
            ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
            ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
        ]
        for (variant, language, theme, host, category) in variants {
            ShinL10n.setLanguage(language, notify: false)
            let data = try HostRender.png(of: welcome(theme: theme), size: HostRender.Device.iPhone.size, theme: host,
                                          contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-onboarding-welcome-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }
}
#endif
