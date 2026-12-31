import Foundation
import XCTest
@testable import ShinVoice

/// #906 §1.3: "Automatic" dictation follows the device language, not Shinphony's UI language.
final class DeviceSpeechLocaleTests: ShinVoiceTestCase {
    func testAutomaticSpeechUsesTheDeviceLanguageList() {
        XCTAssertEqual(AppleSpeechRecorder.deviceSpeechLocale(deviceLanguages: ["zh-Hans-CN", "en-US"]).identifier, "zh-Hans-CN")
        XCTAssertEqual(AppleSpeechRecorder.deviceSpeechLocale(deviceLanguages: nil).identifier, Locale.current.identifier)
        XCTAssertEqual(AppleSpeechRecorder.deviceSpeechLocale(deviceLanguages: [""]).identifier, Locale.current.identifier)
    }
}
