import Foundation
import os
import XCTest
@testable import ShinL10n

/// #906 PR 1 (criterion 1.1): the runtime defaults to English whatever the host locale is, resolves strings from
/// the explicit `<lang>.lproj` sub-bundles, and switches language only through `setLanguage` / `withLanguage`.
final class ShinL10nRuntimeTests: XCTestCase {
    override func tearDown() {
        ShinL10n.setLanguage(.english, notify: false)
        super.tearDown()
    }

    func testDefaultsToEnglishRegardlessOfProcessLocaleAndResolvesExplicitLprojBundles() {
        XCTAssertEqual(AppLanguage.default, .english)
        XCTAssertEqual(ShinL10n.currentLanguage, .english)
        XCTAssertEqual(ShinL10n.currentLocale.identifier, "en")

        let hijacked = Bundle.preferredLocalizations(from: ["en", "zh-Hans", "zh-Hant"], forPreferences: ["zh-Hans-CN"])
        XCTAssertEqual(hijacked.first, "zh-Hans", "a Chinese host locale would pick zh-Hans through Bundle lookup")
        XCTAssertEqual(L10n.Settings.title, "Settings")
        XCTAssertEqual(L10n.Settings.language, "Language")
        XCTAssertEqual(L10n.Common.done, "Done")
        XCTAssertEqual(ShinL10n.tr("settings.title", fallback: "?", language: .english), "Settings")

        ShinL10n.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(ShinL10n.currentLanguage, .simplifiedChinese)
            XCTAssertEqual(L10n.Settings.title, "设置")
            XCTAssertEqual(L10n.Settings.language, "语言")
            XCTAssertEqual(L10n.Common.done, "完成")
        }
        XCTAssertEqual(ShinL10n.currentLanguage, .english)
        ShinL10n.withLanguage(.traditionalChinese) {
            XCTAssertEqual(L10n.Settings.title, "設定")
            XCTAssertEqual(L10n.Settings.language, "語言")
        }
        XCTAssertEqual(ShinL10n.currentLanguage, .english)
        XCTAssertEqual(L10n.Settings.title, "Settings")
        XCTAssertEqual(ShinL10n.tr("settings.title", fallback: "?", language: .traditionalChinese), "設定")
        XCTAssertEqual(ShinL10n.tr("no.such.key", fallback: "Fallback", language: .simplifiedChinese), "Fallback")

        XCTAssertTrue(ShinL10n.setLanguage(.simplifiedChinese, notify: false))
        XCTAssertFalse(ShinL10n.setLanguage(.simplifiedChinese, notify: false))
        XCTAssertEqual(L10n.Settings.title, "设置")
        XCTAssertTrue(ShinL10n.setLanguage(.english, notify: false))

        let completed = OSAllocatedUnfairLock(initialState: 0)
        DispatchQueue.concurrentPerform(iterations: 1_000) { index in
            if index.isMultiple(of: 10) {
                ShinL10n.setLanguage(AppLanguage.allCases[index % AppLanguage.allCases.count], notify: false)
            } else {
                let title = L10n.Settings.title
                XCTAssertTrue(["Settings", "设置", "設定", "設定", "설정", "Einstellungen", "Réglages", "Ajustes"].contains(title))
            }
            completed.withLock { $0 += 1 }
        }
        XCTAssertEqual(completed.withLock { $0 }, 1_000)
        ShinL10n.setLanguage(.english, notify: false)
        XCTAssertEqual(L10n.Settings.title, "Settings")
    }

    func testLanguageCodesEndonymsAndExonyms() {
        XCTAssertEqual(AppLanguage.allCases.map(\.rawValue), ["en", "zh-Hans", "zh-Hant", "ja", "ko", "de", "fr", "es"])
        XCTAssertEqual(AppLanguage.allCases.map(\.endonym),
                       ["English", "简体中文", "繁體中文", "日本語", "한국어", "Deutsch", "Français", "Español"])
        XCTAssertEqual(AppLanguage.byCode(nil), .english)
        XCTAssertEqual(AppLanguage.byCode(""), .english)
        XCTAssertEqual(AppLanguage.byCode("fr"), .french)
        XCTAssertEqual(AppLanguage.byCode("it"), .english)
        XCTAssertEqual(AppLanguage.byCode("en-GB"), .english)
        XCTAssertEqual(AppLanguage.byCode("zh"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.byCode("zh-Hans-CN"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.byCode("zh-CN"), .simplifiedChinese)
        XCTAssertEqual(AppLanguage.byCode("zh-Hant-TW"), .traditionalChinese)
        XCTAssertEqual(AppLanguage.byCode("zh-HK"), .traditionalChinese)
        XCTAssertEqual(AppLanguage.byCode(" zh-Hant "), .traditionalChinese)

        XCTAssertEqual(AppLanguage.allCases.map { L10n.Settings.languageExonym($0) },
                       ["English", "Simplified Chinese", "Traditional Chinese", "Japanese", "Korean", "German",
                        "French", "Spanish"])
        let exonyms: [(AppLanguage, [String])] = [
            (.simplifiedChinese, ["英语", "简体中文", "繁体中文", "日语", "韩语", "德语", "法语", "西班牙语"]),
            (.traditionalChinese, ["英文", "簡體中文", "繁體中文", "日文", "韓文", "德文", "法文", "西班牙文"]),
            (.japanese, ["英語", "簡体字中国語", "繁体字中国語", "日本語", "韓国語", "ドイツ語", "フランス語", "スペイン語"]),
            (.korean, ["영어", "중국어(간체)", "중국어(번체)", "일본어", "한국어", "독일어", "프랑스어", "스페인어"]),
            (.german, ["Englisch", "Chinesisch (vereinfacht)", "Chinesisch (traditionell)", "Japanisch", "Koreanisch",
                       "Deutsch", "Französisch", "Spanisch"]),
            (.french, ["Anglais", "Chinois simplifié", "Chinois traditionnel", "Japonais", "Coréen", "Allemand",
                       "Français", "Espagnol"]),
            (.spanish, ["Inglés", "Chino simplificado", "Chino tradicional", "Japonés", "Coreano", "Alemán",
                        "Francés", "Español"]),
        ]
        for (ui, names) in exonyms {
            ShinL10n.withLanguage(ui) {
                XCTAssertEqual(AppLanguage.allCases.map { L10n.Settings.languageExonym($0) }, names, ui.rawValue)
            }
        }
        ShinL10n.withLanguage(.simplifiedChinese) {
            XCTAssertEqual(L10n.Settings.languageExonym(.simplifiedChinese), "简体中文")
            XCTAssertEqual(L10n.Settings.languageExonym(.english), "英语")
        }
        ShinL10n.withLanguage(.traditionalChinese) {
            XCTAssertEqual(L10n.Settings.languageExonym(.traditionalChinese), "繁體中文")
            XCTAssertEqual(L10n.Settings.languageExonym(.english), "英文")
        }
    }

    func testEveryCoreKeyIsTranslatedInAllEightLanguages() {
        for language in AppLanguage.allCases {
            for key in L10n.coreKeys {
                let value = ShinL10n.lookup(key, language: language)
                XCTAssertNotNil(value, "\(key) missing in \(language.rawValue)")
                XCTAssertFalse(value?.trimmingCharacters(in: .whitespaces).isEmpty ?? true, "\(key) empty in \(language.rawValue)")
            }
        }
        XCTAssertGreaterThanOrEqual(L10n.coreKeys.count, 8)
    }
}
