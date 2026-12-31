#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-53b: the voice flow between the microphone, the controller, the capsule,
/// the preview sheet and the terminal's input. Inserting never presses Enter
/// unless the user chose Insert & Enter.
@MainActor
final class VoiceFlowUIKitTests: XCTestCase {
    private final class PreviewBox {
        var presented: UIViewController?
    }

    private final class SentBox {
        var data: [Data] = []
    }

    private func makeFlow(
        text: String = "deploy to staging",
        settings: VoiceSettings = VoiceSettings(),
        allowAdvanced: (@Sendable () -> Bool)? = nil,
        onError: @escaping (String) -> Void = { _ in }
    ) throws -> (TerminalVoiceFlow, TerminalPageViewController, FakeVoiceRecorder, SentBox, PreviewBox) {
        let page = try PageFixtures.page()
        PageFixtures.host(page, device: .iPhone)
        let sent = SentBox()
        page.bridge.controller.onSend = { sent.data.append($0) }
        let recorder = FakeVoiceRecorder()
        recorder.next = VoiceRecording(text: text, wav: nil, duration: 1.2)
        let controller = VoiceFixtures.controller(
            recorder: recorder, settings: settings, allowAdvanced: allowAdvanced)
        let box = PreviewBox()
        let flow = TerminalVoiceFlow(
            page: page, controller: controller,
            service: FakeVoiceService(), target: { "Mac mini · shell" },
            present: { box.presented = $0 })
        flow.onError = onError
        flow.install()
        return (flow, page, recorder, sent, box)
    }

    func testMicIsMountedInTheFixedTrailingKeyBarSlot() throws {
        let (flow, page, _, _, _) = try makeFlow()
        XCTAssertTrue(page.keyBar.voiceButton === flow.micButton)
        PageFixtures.settle(page.view)
        let frame = PageFixtures.frame(of: flow.micButton, in: page)
        let keyBar = PageFixtures.frame(of: page.keyBar, in: page)
        // R3a: the mic sits just left of Return, the outermost fixed key.
        let returnKey = PageFixtures.frame(of: page.keyBar.returnKey, in: page)
        XCTAssertGreaterThanOrEqual(frame.minX, page.view.bounds.width - 160)
        XCTAssertLessThanOrEqual(frame.maxX, returnKey.minX + 0.5)
        XCTAssertLessThanOrEqual(returnKey.maxX, keyBar.maxX + 0.5)
    }

    func testCapsuleAppearsWhileRecordingAndHidesWhenCancelled() async throws {
        let (flow, page, _, _, _) = try makeFlow()
        await flow.holdStart()
        XCTAssertFalse(flow.capsule.isHidden)
        XCTAssertTrue(page.voiceCapsule === flow.capsule)
        await flow.cancel()
        XCTAssertTrue(flow.capsule.isHidden)
        XCTAssertTrue(page.voiceCapsule?.isHidden ?? true)
    }

    func testReleaseShowsThePreviewAndInsertSendsTheEditedTextWithoutEnter() async throws {
        let (flow, page, _, sent, box) = try makeFlow(text: "deploy to staging")
        await flow.holdStart()
        await flow.release()
        guard let preview = (box.presented as? UINavigationController)?.viewControllers.first as? VoicePreviewSheetViewController else {
            return XCTFail("the preview sheet is presented, got \(String(describing: box.presented))")
        }
        preview.loadViewIfNeeded()
        XCTAssertEqual(preview.textView.text, "deploy to staging")
        preview.setTextForTesting("deploy to staging now")
        await preview.insert(.insert)
        XCTAssertEqual(sent.data.count, 1)
        XCTAssertEqual(String(decoding: sent.data[0], as: UTF8.self), "deploy to staging now")
    }

    func testInsertAndEnterAppendsOneReturn() async throws {
        let (flow, page, _, sent, box) = try makeFlow(text: "ls")
        await flow.holdStart()
        await flow.release()
        guard let preview = (box.presented as? UINavigationController)?.viewControllers.first as? VoicePreviewSheetViewController else {
            return XCTFail("preview missing")
        }
        preview.loadViewIfNeeded()
        await preview.insert(.insertAndEnter)
        XCTAssertEqual(String(decoding: sent.data[0], as: UTF8.self), "ls\r")
    }

    func testSkipPreviewInsertsWithoutShowingTheSheet() async throws {
        let (flow, page, _, sent, box) = try makeFlow(
            text: "make test", settings: VoiceSettings(skipPreview: true))
        await flow.holdStart()
        await flow.release()
        XCTAssertNil(box.presented)
        XCTAssertEqual(String(decoding: sent.data[0], as: UTF8.self), "make test")
    }

    /// #740: recognition stopped while recording, so the text may be incomplete; it is shown, not typed.
    func testSkipPreviewStillShowsTheSheetWhenTheRecordingHasANote() async throws {
        // The flow holds its page weakly: keep it for the test.
        let (flow, page, recorder, sent, box) = try makeFlow(
            text: "make test", settings: VoiceSettings(skipPreview: true))
        defer { _ = page }
        recorder.next = VoiceRecording(
            text: "make test", wav: nil, duration: 70, note: "Recognition stopped early. Check the text.")
        await flow.holdStart()
        await flow.release()
        XCTAssertTrue(sent.data.isEmpty)
        guard let preview = (box.presented as? UINavigationController)?.viewControllers.first as? VoicePreviewSheetViewController else {
            return XCTFail("preview missing")
        }
        preview.loadViewIfNeeded()
        XCTAssertEqual(preview.textView.text, "make test")
        XCTAssertFalse(preview.noteLabel.isHidden)
        XCTAssertEqual(preview.noteLabel.text, "Recognition stopped early. Check the text.")
    }

    func testReadOnlySessionRefusesInsertAndKeepsTheUsersText() async throws {
        let (flow, page, _, sent, box) = try makeFlow(text: "rm -rf build")
        page.bridge.isReadOnly = true
        await flow.holdStart()
        await flow.release()
        guard let preview = (box.presented as? UINavigationController)?.viewControllers.first as? VoicePreviewSheetViewController else {
            return XCTFail("preview missing")
        }
        preview.loadViewIfNeeded()
        await preview.insert(.insert)
        XCTAssertTrue(sent.data.isEmpty)
        XCTAssertEqual(preview.textView.text, "rm -rf build")
        XCTAssertFalse(preview.noteLabel.isHidden)
        XCTAssertEqual(preview.noteLabel.text, "The session is not connected. Your text is still here.")
    }

    func testBeginningWithALockedCloudEngineReportsWhyAndRecordsNothing() async throws {
        var errors: [String] = []
        let (flow, _, recorder, _, _) = try makeFlow(
            settings: VoiceSettings(engine: .soniox, sonioxKey: "test-key"),
            allowAdvanced: { false }, onError: { errors.append($0) })
        await flow.holdStart()
        XCTAssertEqual(recorder.starts, 0)
        XCTAssertEqual(errors.count, 1)
        XCTAssertTrue(errors[0].contains("Shinphony Pro"))
        await flow.cancel()
    }

    func testThePageRefusesEmptyTextAndReportsAReason() throws {
        let page = try PageFixtures.page()
        PageFixtures.host(page, device: .iPhone)
        var sent: [Data] = []
        page.bridge.controller.onSend = { sent.append($0) }
        XCTAssertEqual(page.insertVoiceText("   ", andEnter: false), "There is no text to insert.")
        XCTAssertTrue(sent.isEmpty)
        XCTAssertNil(page.insertVoiceText("ok", andEnter: false))
        XCTAssertEqual(String(decoding: sent[0], as: UTF8.self), "ok")
    }

    func testUninstallDropsTheControllerCallbackAndTheKeyBarSlot() throws {
        let (flow, page, _, _, _) = try makeFlow()
        XCTAssertNotNil(flow.controller.onChange)
        XCTAssertTrue(page.keyBar.voiceButton === flow.micButton)
        flow.uninstall()
        XCTAssertNil(flow.controller.onChange)
        XCTAssertNil(page.keyBar.voiceButton)
        XCTAssertNil(page.voiceCapsule)
    }
}
#endif
