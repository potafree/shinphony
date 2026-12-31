import Foundation
import ShinModels
import ShinShared
import XCTest
@testable import ShinVoice

@MainActor
final class VoiceInputControllerTests: ShinVoiceTestCase {
    private func makeController(recorder: FakeVoiceRecorder, settings: VoiceSettings, allowAdvanced: (@Sendable () -> Bool)? = nil, transport: CapturingTransport = CapturingTransport()) -> VoiceInputController {
        VoiceInputController(recorder: recorder, service: VoiceCloudClient(transport: transport), loadSettings: { settings }, allowAdvanced: allowAdvanced)
    }

    func testFreeAppleEngineWorksPostProcessingSkipped() async throws {
        let rec = FakeVoiceRecorder()
        let c = makeController(recorder: rec, settings: VoiceSettings(postEnabled: true, postBaseUrl: "https://example.invalid/v1", postKey: "k", defaultStyleId: "polish"), allowAdvanced: { false })
        try await c.begin(hold: true)
        XCTAssertEqual(c.phase, .recording)
        XCTAssertFalse(c.settings.postConfigured)
        let r = try await c.finish()
        XCTAssertEqual(r?.text, "hello world")
        XCTAssertEqual(r?.style.isRaw, true)
    }

    func testFreeCloudEngineAsksForProAndDoesNotRecord() async throws {
        let rec = FakeVoiceRecorder()
        let c = makeController(recorder: rec, settings: VoiceSettings(engine: .soniox, sonioxKey: "k"), allowAdvanced: { false })
        do {
            try await c.begin(hold: true)
            XCTFail("expected throw")
        } catch let e as VoiceServiceError {
            XCTAssertTrue(e.message.contains("Shinphony Pro"), e.message)
        }
        XCTAssertEqual(rec.starts, 0)
        XCTAssertEqual(c.phase, .idle)
    }

    func testAppleEngineOnDeviceTranscriptPartialsAndLevels() async throws {
        let rec = FakeVoiceRecorder()
        let c = makeController(recorder: rec, settings: VoiceSettings())
        try await c.begin(hold: true)
        XCTAssertEqual(c.phase, .recording)
        XCTAssertEqual(rec.lastOnDevice, true)
        rec.emitLevel(0.8)
        rec.emitPartial("hel")
        let deadline = ContinuousClock.now + .seconds(2)
        while (c.levels.last != 0.8 || c.partial != "hel") && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(c.levels.last, 0.8)
        XCTAssertEqual(c.partial, "hel")
        let r = try await c.finish()
        XCTAssertEqual(r?.text, "hello world")
        XCTAssertEqual(r?.original, "hello world")
        XCTAssertEqual(c.phase, .idle)
    }

    /// #740: recognition that stopped early says so in the result, with the text that was kept.
    func testRecordingNoteReachesTheResult() async throws {
        let rec = FakeVoiceRecorder()
        rec.next = VoiceRecording(text: "kept words", wav: nil, duration: 70, note: "Recognition stopped early. Check the text.")
        let c = makeController(recorder: rec, settings: VoiceSettings())
        try await c.begin(hold: false)
        let r = try await c.finish()
        XCTAssertEqual(r?.text, "kept words")
        XCTAssertEqual(r?.note, "Recognition stopped early. Check the text.")
    }

    func testCloudEngineTranscribesWAVAndAppliesDefaultStyle() async throws {
        let transport = CapturingTransport()
        let rec = FakeVoiceRecorder()
        rec.next = VoiceRecording(text: "", wav: silenceWav(16000), duration: 1)
        let settings = VoiceSettings(engine: .openAiCompatible, openAiBaseUrl: "http://127.0.0.1:9/v1", openAiKey: "k", postEnabled: true, postBaseUrl: "http://127.0.0.1:9/v1", postKey: "k", defaultStyleId: "polish")
        let c = makeController(recorder: rec, settings: settings, transport: transport)
        try await c.begin(hold: false)
        XCTAssertEqual(rec.lastOnDevice, false)
        XCTAssertTrue(c.toggled)
        let r = try await c.finish()
        XCTAssertEqual(r?.original, "列出当前目录")
        XCTAssertEqual(r?.text, "POLISHED: 列出当前目录")
        XCTAssertEqual(r?.style.id, "polish")
    }

    func testTooShortCloudRecordingsAndEmptyTranscriptsReturnNil() async throws {
        let rec = FakeVoiceRecorder()
        rec.next = VoiceRecording(text: "", wav: silenceWav(100), duration: 0)
        let c = makeController(recorder: rec, settings: VoiceSettings(engine: .openAiCompatible, openAiKey: "k"))
        try await c.begin(hold: true)
        let short = try await c.finish()
        XCTAssertNil(short)
        rec.next = VoiceRecording(text: "  ", wav: nil, duration: 0)
        let apple = makeController(recorder: rec, settings: VoiceSettings())
        try await apple.begin(hold: true)
        let empty = try await apple.finish()
        XCTAssertNil(empty)
    }

    func testCancelStopsRecorderAndNothingReturned() async throws {
        let rec = FakeVoiceRecorder()
        let c = makeController(recorder: rec, settings: VoiceSettings())
        try await c.begin(hold: true)
        await c.cancel()
        XCTAssertEqual(rec.cancels, 1)
        XCTAssertEqual(c.phase, .idle)
        let after = try await c.finish()
        XCTAssertNil(after)
    }

    func testUnconfiguredCloudEngineRefusesToStart() async throws {
        let rec = FakeVoiceRecorder()
        let c = makeController(recorder: rec, settings: VoiceSettings(engine: .bailian))
        do {
            try await c.begin(hold: true)
            XCTFail("expected throw")
        } catch is VoiceServiceError {}
        XCTAssertEqual(rec.starts, 0)
        XCTAssertEqual(c.phase, .idle)
    }
}
