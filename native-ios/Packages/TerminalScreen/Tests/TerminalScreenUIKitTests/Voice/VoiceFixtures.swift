#if canImport(UIKit)
import Foundation
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
@testable import TerminalScreen

/// NR-53b: shared fakes and small helpers for the voice UI tests.
@MainActor
enum VoiceFixtures {
    static func settings(_ engine: VoiceEngine = .apple, post: Bool = false) -> VoiceSettings {
        VoiceSettings(
            engine: engine,
            openAiKey: engine == .openAiCompatible ? "test-key" : "",
            bailianKey: engine == .bailian ? "test-key" : "",
            sonioxKey: engine == .soniox ? "test-key" : "",
            postEnabled: post,
            postBaseUrl: post ? "https://example.invalid/v1" : VoiceSettings.defaultPostBaseUrl,
            postModel: post ? "test-model" : VoiceSettings.defaultPostModel,
            postKey: post ? "test-key" : "")
    }

    static func controller(
        recorder: FakeVoiceRecorder,
        settings: VoiceSettings = VoiceSettings(),
        allowAdvanced: (@Sendable () -> Bool)? = nil
    ) -> VoiceInputController {
        VoiceInputController(
            recorder: recorder, service: FakeVoiceService(), loadSettings: { settings },
            allowAdvanced: allowAdvanced)
    }

    /// Lets the controller's level and partial tasks consume what the fake emitted.
    static func settleAsync() async {
        for _ in 0 ..< 4 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(5))
        await Task.yield()
    }

    static func result(
        original: String = "raw text",
        text: String? = nil,
        style: VoiceStyle = VoiceSettings.builtInStyles[0],
        settings: VoiceSettings = VoiceSettings(),
        note: String = ""
    ) -> VoiceResult {
        VoiceResult(original: original, text: text ?? original, style: style, settings: settings, note: note)
    }

    static func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    static func labels(in view: UIView) -> [UILabel] {
        descendants(of: view).compactMap { $0 as? UILabel }
    }

    static func label(_ text: String, in view: UIView) -> UILabel? {
        labels(in: view).first { $0.text == text }
    }
}

final class FakeVoiceService: VoiceCloudServing, @unchecked Sendable {
    var transcribeResult = "cloud text"
    var postResult = VoicePostResult(text: "", timedOut: false)
    var postError: VoiceServiceError?
    private(set) var transcribeCalls = 0
    private(set) var postCalls = 0
    var postHandler: ((VoiceStyle, String) -> VoicePostResult)?

    func transcribe(_ settings: VoiceSettings, wav: Data) async throws -> String {
        transcribeCalls += 1
        return transcribeResult
    }

    func postProcess(_ settings: VoiceSettings, style: VoiceStyle, transcript: String) async throws -> VoicePostResult {
        postCalls += 1
        if let postError { throw postError }
        if let postHandler { return postHandler(style, transcript) }
        if style.isRaw { return VoicePostResult(text: transcript, timedOut: false) }
        return VoicePostResult(text: "POLISHED: \(transcript)", timedOut: false)
    }
}
#endif
