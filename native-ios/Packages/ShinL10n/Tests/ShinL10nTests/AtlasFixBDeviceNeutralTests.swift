import XCTest
@testable import ShinL10n

final class AtlasFixBDeviceNeutralTests: XCTestCase {
    override func tearDown() {
        ShinL10n.setLanguage(.english, notify: false)
        super.tearDown()
    }

    func testDeviceReferentialCopyIsDeviceNeutralInEveryLanguage() {
        for language in [AppLanguage.english, .simplifiedChinese, .traditionalChinese] {
            ShinL10n.withLanguage(language) {
                let strings = [L10n.Screen.explainNotInstalled, L10n.App.takeoverBody, L10n.App.addPhoneKey]
                for text in strings {
                    for banned in ["phone", "Phone", "手机", "手機"] {
                        XCTAssertFalse(text.contains(banned), "\(language): \(text)")
                    }
                }
            }
        }
        XCTAssertTrue(L10n.Screen.explainNotInstalled.contains("on your device"))
        ShinL10n.withLanguage(.simplifiedChinese) { XCTAssertTrue(L10n.Screen.explainNotInstalled.contains("在你的设备上")) }
        ShinL10n.withLanguage(.traditionalChinese) { XCTAssertTrue(L10n.Screen.explainNotInstalled.contains("在你的裝置上")) }
    }

    func testPadTitleExistsInEveryLanguage() {
        XCTAssertEqual(L10n.Settings.Security.pad, "iPad")
        ShinL10n.withLanguage(.simplifiedChinese) { XCTAssertEqual(L10n.Settings.Security.pad, "iPad") }
        ShinL10n.withLanguage(.traditionalChinese) { XCTAssertEqual(L10n.Settings.Security.pad, "iPad") }
    }
}
