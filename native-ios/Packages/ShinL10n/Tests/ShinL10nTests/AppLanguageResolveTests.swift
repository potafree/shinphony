import Foundation
import XCTest
@testable import ShinL10n

/// #952 PR 1 (criterion 1a): Follow System resolves the device's preferred languages and region to a supported
/// language, deterministically and without reading the process locale.
final class AppLanguageResolveTests: XCTestCase {
    func testResolvePreferredLanguagesAndRegion() {
        func resolve(_ languages: [String], _ region: String? = nil) -> AppLanguage {
            AppLanguage.resolve(preferredLanguages: languages, regionCode: region)
        }
        XCTAssertEqual(resolve(["zh-Hans"]), .simplifiedChinese)
        XCTAssertEqual(resolve(["zh-Hans-CN"]), .simplifiedChinese)
        XCTAssertEqual(resolve(["zh-CN"]), .simplifiedChinese)
        XCTAssertEqual(resolve(["zh-SG"]), .simplifiedChinese)
        XCTAssertEqual(resolve(["zh-Hans-US"], "US"), .simplifiedChinese)
        XCTAssertEqual(resolve(["zh-Hant"]), .traditionalChinese)
        XCTAssertEqual(resolve(["zh-Hant-TW"]), .traditionalChinese)
        XCTAssertEqual(resolve(["zh-TW"]), .traditionalChinese)
        XCTAssertEqual(resolve(["zh-HK"]), .traditionalChinese)
        XCTAssertEqual(resolve(["zh-MO"]), .traditionalChinese)
        XCTAssertEqual(resolve(["zh-Hant-HK"], "HK"), .traditionalChinese)
        XCTAssertEqual(resolve(["zh"], "TW"), .traditionalChinese)
        XCTAssertEqual(resolve(["zh"], "HK"), .traditionalChinese)
        XCTAssertEqual(resolve(["zh"], "MO"), .traditionalChinese)
        XCTAssertEqual(resolve(["zh"], "CN"), .simplifiedChinese)
        XCTAssertEqual(resolve(["zh"], nil), .simplifiedChinese)
        XCTAssertEqual(resolve(["en"]), .english)
        XCTAssertEqual(resolve(["en-US"], "CN"), .english)
        XCTAssertEqual(resolve(["en-GB"], "TW"), .english)
        // #952 PR 3: Japanese, Korean, German, French and Spanish, bare and regional.
        XCTAssertEqual(resolve(["ja"]), .japanese)
        XCTAssertEqual(resolve(["ja-JP"], "US"), .japanese)
        XCTAssertEqual(resolve(["ko"]), .korean)
        XCTAssertEqual(resolve(["ko-KR"], "SG"), .korean)
        XCTAssertEqual(resolve(["de"]), .german)
        XCTAssertEqual(resolve(["de-AT"]), .german)
        XCTAssertEqual(resolve(["de-CH"], "CH"), .german)
        XCTAssertEqual(resolve(["fr"]), .french)
        XCTAssertEqual(resolve(["fr-CA"], "CA"), .french)
        XCTAssertEqual(resolve(["fr_BE"]), .french)
        XCTAssertEqual(resolve(["es"]), .spanish)
        XCTAssertEqual(resolve(["es-419"]), .spanish)
        XCTAssertEqual(resolve(["es-MX"], "US"), .spanish)
        // The first supported entry wins, in device order; unsupported ones are skipped, not mapped to English.
        XCTAssertEqual(resolve(["fr-FR", "zh-Hant-TW", "en-US"]), .french)
        XCTAssertEqual(resolve(["ja-JP", "en-US", "zh-Hans-CN"]), .japanese)
        XCTAssertEqual(resolve(["pt-BR", "it-IT", "ko-KR", "en-US"]), .korean)
        XCTAssertEqual(resolve(["nl-NL", "de-DE"], "NL"), .german)
        XCTAssertEqual(resolve(["en-US", "es-ES"], "ES"), .english)
        // No supported language: the region decides, else English.
        XCTAssertEqual(resolve(["pt-BR"], "TW"), .traditionalChinese)
        XCTAssertEqual(resolve(["it-IT"], "MO"), .traditionalChinese)
        XCTAssertEqual(resolve(["ru-RU"], "HK"), .traditionalChinese)
        XCTAssertEqual(resolve(["pt-PT"], "CN"), .simplifiedChinese)
        XCTAssertEqual(resolve(["ms-MY"], "SG"), .simplifiedChinese)
        XCTAssertEqual(resolve(["th-TH"], "JP"), .japanese)
        XCTAssertEqual(resolve(["vi-VN"], "KR"), .korean)
        XCTAssertEqual(resolve(["tr-TR"], "DE"), .german)
        XCTAssertEqual(resolve(["pl-PL"], "AT"), .german)
        XCTAssertEqual(resolve(["ar"], "FR"), .french)
        for region in ["ES", "MX", "AR", "CO", "CL", "PE"] {
            XCTAssertEqual(resolve(["ca-ES"], region), .spanish, region)
        }
        // Multilingual regions do not force one language.
        for region in ["CH", "CA", "BE", "US", "GB", "BR"] {
            XCTAssertEqual(resolve(["xx"], region), .english, region)
        }
        XCTAssertEqual(resolve(["xx"], nil), .english)
        XCTAssertEqual(resolve([], nil), .english)
        XCTAssertEqual(resolve([], "HK"), .traditionalChinese)
        XCTAssertEqual(resolve([], " jp "), .japanese)
        XCTAssertEqual(resolve(["  "], "us"), .english)
        // byCode keeps its meaning.
        XCTAssertEqual(AppLanguage.byCode("fr"), .french)
        XCTAssertEqual(AppLanguage.byCode("pt-BR"), .english)
        XCTAssertEqual(AppLanguage.byCode("zh-MO"), .traditionalChinese)
        XCTAssertNil(AppLanguage.supported("pt"))
        XCTAssertNil(AppLanguage.supported("jav"))
        XCTAssertNil(AppLanguage.supported("des"))
        XCTAssertEqual(AppLanguage.supported("zh-Hant-MO"), .traditionalChinese)
        XCTAssertEqual(AppLanguage.supported("ja-Jpan-JP"), .japanese)
        XCTAssertEqual(AppLanguage.supported("KO_kr"), .korean)
        XCTAssertEqual(AppLanguage.supported(" es-ES "), .spanish)
    }

    func testSelectionStoredCodesAndResolution() {
        XCTAssertEqual(AppLanguageSelection.default, .system)
        XCTAssertEqual(AppLanguageSelection(storedCode: nil), .system)
        XCTAssertEqual(AppLanguageSelection(storedCode: ""), .system)
        XCTAssertEqual(AppLanguageSelection(storedCode: "system"), .system)
        XCTAssertEqual(AppLanguageSelection(storedCode: "klingon"), .system)
        XCTAssertEqual(AppLanguageSelection(storedCode: "en"), .explicit(.english))
        XCTAssertEqual(AppLanguageSelection(storedCode: "zh-Hans"), .explicit(.simplifiedChinese))
        XCTAssertEqual(AppLanguageSelection(storedCode: "zh-Hant-TW"), .explicit(.traditionalChinese))
        XCTAssertEqual(AppLanguageSelection.system.storedCode, "system")
        XCTAssertEqual(AppLanguageSelection.explicit(.traditionalChinese).storedCode, "zh-Hant")
        XCTAssertEqual(AppLanguageSelection.system.resolved(system: .simplifiedChinese), .simplifiedChinese)
        XCTAssertEqual(AppLanguageSelection.explicit(.english).resolved(system: .simplifiedChinese), .english)
        XCTAssertEqual(AppLanguageSelection(storedCode: "de"), .explicit(.german))
        XCTAssertEqual(AppLanguageSelection(storedCode: "ja-JP"), .explicit(.japanese))
        XCTAssertEqual(AppLanguageSelection.explicit(.spanish).storedCode, "es")
        XCTAssertEqual(AppLanguageSelection.allOptions,
                       [.system, .explicit(.english), .explicit(.simplifiedChinese), .explicit(.traditionalChinese),
                        .explicit(.japanese), .explicit(.korean), .explicit(.german), .explicit(.french),
                        .explicit(.spanish)])
        // Initial runtime state stays English until the app bootstrap runs.
        XCTAssertEqual(ShinL10n.currentLanguage, .english)
    }

    func testFollowSystemStringsInEightLanguages() {
        let expected: [AppLanguage: String] = [
            .english: "Follow System", .simplifiedChinese: "跟随系统", .traditionalChinese: "跟隨系統",
            .japanese: "システムに従う", .korean: "시스템 설정 따르기", .german: "Wie System",
            .french: "Langue du système", .spanish: "Idioma del sistema",
        ]
        XCTAssertEqual(Set(expected.keys), Set(AppLanguage.allCases))
        for (language, value) in expected {
            ShinL10n.withLanguage(language) {
                XCTAssertEqual(L10n.Settings.followSystem, value, language.rawValue)
            }
        }
    }
}
