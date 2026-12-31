import Foundation
import ShinModels
import XCTest
@testable import ShinVoice

final class VoiceSettingsPortTests: ShinVoiceTestCase {
    func testSettingsRoundTripsWithoutLeakingKeysIntoPublicJSON() throws {
        let s = VoiceSettings(engine: .bailian, language: "zh-CN", bailianKey: "test-secret", postEnabled: true, postKey: "test-post", defaultStyleId: "polish", customStyles: [VoiceStyle(id: "c1", name: "Japanese", prompt: "Translate to Japanese")])
        let data = try JSONEncoder().encode(s)
        let json = String(data: data, encoding: .utf8)!
        XCTAssertFalse(json.contains("test-secret"))
        XCTAssertFalse(json.contains("test-post"))
        let back = try JSONDecoder().decode(VoiceSettings.self, from: data).withSecretKeys(s.secretKeys)
        XCTAssertEqual(back.engine, .bailian)
        XCTAssertEqual(back.language, "zh-CN")
        XCTAssertEqual(back.bailianKey, "test-secret")
        XCTAssertEqual(back.defaultStyle.id, "polish")
        XCTAssertTrue(back.styles.contains { $0.name == "Japanese" })
    }

    func testStylesOtherThanOriginalNeedConfiguredPostProcessor() {
        let s = VoiceSettings(defaultStyleId: "polish")
        XCTAssertEqual(s.availableStyles.map(\.id), ["raw"])
        XCTAssertEqual(s.defaultStyle.id, "raw")
        XCTAssertEqual(s.copyWith(postEnabled: true, postKey: "k").defaultStyle.id, "polish")
    }

    func testCorruptStoredValuesFallBackToDefaults() throws {
        let json = #"{"engine":"nope","language":"xx","customStyles":[1,{}]}"#
        let decoded = try JSONDecoder().decode(VoiceSettings.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.engine, .apple)
        XCTAssertEqual(decoded.language, "auto")
        XCTAssertTrue(decoded.customStyles.isEmpty)
    }
}
