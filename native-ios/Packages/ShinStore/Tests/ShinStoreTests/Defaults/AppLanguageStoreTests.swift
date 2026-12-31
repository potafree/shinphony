import Foundation
import ShinL10n
import XCTest
@testable import ShinStore

/// #906 PR 1 (criterion 1.2): the UI language is stored under the Flutter namespace, a fresh install on a Chinese
/// device still starts in English, and a language picked for Shinphony in iOS Settings while the app was closed wins.
final class AppLanguageStoreTests: XCTestCase {
    func testPersistsUnderFlutterNamespaceDefaultsToEnglishAndRespectsExplicitPerAppOverride() async throws {
        XCTAssertEqual(DefaultsKeys.appLanguage.storedName, "flutter.shinphony.appLanguage.v1")
        XCTAssertEqual(DefaultsKeys.appLanguage.group, .u11)
        XCTAssertNotNil(DefaultsCatalog.entry(forStoredName: "flutter.shinphony.appLanguage.v1"))

        // #952: unset means Follow System; a test that injects no system languages still starts in English.
        let preferences = InMemoryAppLanguagePreferences(globalAppleLanguages: ["zh-Hans-CN"])
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(
            preferences: preferences, systemPreferredLanguages: { ["en-US"] }, systemRegionCode: { "US" }), .english)
        XCTAssertNil(preferences.storedLanguageCode)
        XCTAssertNil(preferences.perAppAppleLanguages)
        XCTAssertEqual(preferences.writeCount, 0)

        let backend = InMemoryDefaultsBackend()
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        try await store.write(AppLanguage.simplifiedChinese.rawValue, to: DefaultsKeys.appLanguage, receipt: receipt)
        let stored = await backend.snapshot()
        XCTAssertEqual(stored["flutter.shinphony.appLanguage.v1"], .string("zh-Hans"))
        guard case .ok("zh-Hans") = await store.read(DefaultsKeys.appLanguage) else {
            return XCTFail("appLanguage did not read back")
        }

        preferences.storedLanguageCode = "zh-Hans"
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(preferences: preferences), .simplifiedChinese)
        preferences.storedLanguageCode = "klingon"
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(
            preferences: preferences, systemPreferredLanguages: { ["en-US"] }, systemRegionCode: { nil }), .english)

        AppLanguageBootstrap.recordChoice(.simplifiedChinese, preferences: preferences)
        XCTAssertEqual(preferences.storedLanguageCode, "zh-Hans")
        XCTAssertEqual(preferences.perAppAppleLanguages, ["zh-Hans"])
        XCTAssertEqual(preferences.syncedAppleLanguage, "zh-Hans")
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(preferences: preferences), .simplifiedChinese)

        preferences.perAppAppleLanguages = ["zh-Hant-TW"]
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(preferences: preferences), .traditionalChinese)
        XCTAssertEqual(preferences.storedLanguageCode, "zh-Hant")
        XCTAssertEqual(preferences.syncedAppleLanguage, "zh-Hant-TW")
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(preferences: preferences), .traditionalChinese)

        let fresh = InMemoryAppLanguagePreferences(globalAppleLanguages: ["zh-Hant-TW"])
        fresh.perAppAppleLanguages = ["zh-Hans"]
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(preferences: fresh), .simplifiedChinese)

        let guarded = InMemoryAppLanguagePreferences()
        guarded.storedLanguageCode = "zh-Hant"
        XCTAssertEqual(AppLanguageBootstrap.bootstrapStartupLanguage(
            environment: ["XCTestConfigurationFilePath": "/tmp/x.xctestconfiguration"], arguments: [],
            preferences: guarded), .english)
        XCTAssertEqual(AppLanguageBootstrap.bootstrapStartupLanguage(
            environment: [:], arguments: ["Shinphony", "-ShinAppLanguage", "zh-Hans"], preferences: guarded),
            .simplifiedChinese)
        XCTAssertEqual(AppLanguageBootstrap.bootstrapStartupLanguage(
            environment: [:], arguments: ["Shinphony"], preferences: guarded,
            systemPreferredLanguages: { ["en-US"] }, systemRegionCode: { nil }), .traditionalChinese)
        XCTAssertEqual(guarded.writeCount, 1)
    }

    func testUserDefaultsPreferencesReadTheFlutterKey() throws {
        let suite = "shinstore-language-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = SystemAppLanguagePreferences(defaults: defaults, readsPerAppDomain: false)
        XCTAssertNil(preferences.storedLanguageCode)
        preferences.storedLanguageCode = "zh-Hant"
        XCTAssertEqual(defaults.string(forKey: "flutter.shinphony.appLanguage.v1"), "zh-Hant")
        XCTAssertNil(preferences.perAppAppleLanguages)
        XCTAssertEqual(AppLanguageBootstrap.resolveStartupLanguage(
            preferences: preferences, systemPreferredLanguages: { [] }, systemRegionCode: { nil }), .traditionalChinese)
    }

    /// #952 PR 1 (criterion 1b): unset or `system` follows the device (preferred languages, then region); an
    /// in-app pick overrides it and is mirrored to the per-app `AppleLanguages`; going back to Follow System clears
    /// the per-app list so iOS Settings and the extensions follow the device again.
    func testDefaultFollowsSystemExplicitOverridesAndResetClearsPerAppLanguages() {
        let preferences = InMemoryAppLanguagePreferences()
        var device = ["zh-Hans-CN", "en-US"]
        var region: String? = "CN"
        func startup() -> AppLanguage {
            AppLanguageBootstrap.resolveStartupLanguage(
                preferences: preferences, systemPreferredLanguages: { device }, systemRegionCode: { region })
        }
        XCTAssertEqual(AppLanguageBootstrap.storedSelection(preferences: preferences), .system)
        XCTAssertEqual(startup(), .simplifiedChinese)
        XCTAssertEqual(preferences.writeCount, 0, "detection writes nothing")
        device = ["zh-Hant-TW"]; region = "TW"
        XCTAssertEqual(startup(), .traditionalChinese)
        device = ["pt-BR"]; region = "HK"
        XCTAssertEqual(startup(), .traditionalChinese)
        device = ["fr-FR"]; region = "HK"
        XCTAssertEqual(startup(), .french)
        device = ["de-DE"]; region = "DE"
        XCTAssertEqual(startup(), .german)
        device = ["it-IT"]; region = "CH"
        XCTAssertEqual(startup(), .english)

        AppLanguageBootstrap.recordSelection(.explicit(.simplifiedChinese), preferences: preferences)
        XCTAssertEqual(preferences.storedLanguageCode, "zh-Hans")
        XCTAssertEqual(preferences.perAppAppleLanguages, ["zh-Hans"])
        XCTAssertEqual(preferences.syncedAppleLanguage, "zh-Hans")
        XCTAssertEqual(AppLanguageBootstrap.storedSelection(preferences: preferences), .explicit(.simplifiedChinese))
        device = ["en-US"]; region = "US"
        XCTAssertEqual(startup(), .simplifiedChinese, "an explicit pick wins over the device")

        AppLanguageBootstrap.recordSelection(.system, preferences: preferences)
        XCTAssertEqual(preferences.storedLanguageCode, "system")
        XCTAssertNil(preferences.perAppAppleLanguages)
        XCTAssertNil(preferences.syncedAppleLanguage)
        XCTAssertEqual(AppLanguageBootstrap.storedSelection(preferences: preferences), .system)
        XCTAssertEqual(startup(), .english)
        device = ["zh-Hant-HK"]; region = "HK"
        XCTAssertEqual(startup(), .traditionalChinese)

        // iOS Settings › Apps › Shinphony › Language changed while closed: adopted as an explicit pick.
        preferences.perAppAppleLanguages = ["zh-Hans-CN"]
        XCTAssertEqual(startup(), .simplifiedChinese)
        XCTAssertEqual(preferences.storedLanguageCode, "zh-Hans")
        XCTAssertEqual(preferences.syncedAppleLanguage, "zh-Hans-CN")
        XCTAssertEqual(AppLanguageBootstrap.storedSelection(preferences: preferences), .explicit(.simplifiedChinese))

        // Launch: XCTest stays English even when the device is Chinese; production detects.
        let fresh = InMemoryAppLanguagePreferences()
        XCTAssertEqual(AppLanguageBootstrap.bootstrapStartupLanguage(
            environment: ["XCTestConfigurationFilePath": "/tmp/x"], arguments: [], preferences: fresh,
            systemPreferredLanguages: { ["zh-Hans-CN"] }, systemRegionCode: { "CN" }), .english)
        XCTAssertEqual(AppLanguageBootstrap.bootstrapStartupLanguage(
            environment: [:], arguments: [], preferences: fresh,
            systemPreferredLanguages: { ["zh-Hant-MO"] }, systemRegionCode: { "MO" }), .traditionalChinese)
        XCTAssertEqual(AppLanguageBootstrap.detectSystemLanguage(
            environment: ["XCTestConfigurationFilePath": "/tmp/x"]), .english)
        XCTAssertEqual(AppLanguageBootstrap.detectSystemLanguage(
            environment: [:], preferredLanguages: { ["zh-TW"] }, regionCode: { nil }), .traditionalChinese)
    }
}
