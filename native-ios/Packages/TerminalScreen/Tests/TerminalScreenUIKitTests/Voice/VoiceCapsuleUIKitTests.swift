#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-53b moved case 4: the live recording capsule. It shows the waveform,
/// the live partial transcript and the drag-up-to-cancel hint, sits centred
/// above the key bar, and clamps its pill radius to half its height (NR09).
@MainActor
final class VoiceCapsuleUIKitTests: XCTestCase {
    private func recordingCapsule() async throws -> (VoiceCapsuleView, VoiceInputController, FakeVoiceRecorder) {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        try await controller.begin(hold: true)
        recorder.emitLevel(0.62)
        recorder.emitLevel(0.9)
        recorder.emitPartial("部署到 staging")
        await VoiceFixtures.settleAsync()
        let capsule = VoiceCapsuleView(theme: .shinphonyDark, controller: controller)
        return (capsule, controller, recorder)
    }

    func testCapsuleShowsTheWaveformLiveTranscriptAndCancelHint() async throws {
        let (capsule, controller, _) = try await recordingCapsule()
        HostRender.host(UIViewController(), size: HostRender.Device.iPhone.size)
        capsule.frame = CGRect(x: 0, y: 0, width: 360, height: 96)
        capsule.layoutIfNeeded()

        capsule.refresh()
        XCTAssertEqual(capsule.partialLabel.text, "部署到 staging")
        XCTAssertFalse(capsule.partialLabel.isHidden)
        XCTAssertEqual(capsule.hintLabel.text, "Release to finish · slide up to cancel")
        XCTAssertEqual(capsule.waveformView.levels.count, controller.levels.count)
        XCTAssertEqual(capsule.waveformView.levels.last ?? 0, 0.9, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(capsule.clockLabel.text?.count ?? 0, 3)
        XCTAssertGreaterThanOrEqual(capsule.cancelButton.bounds.width, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(capsule.cancelButton.bounds.height, ShinHitSize.touch)

        controller.armCancel(true)
        capsule.refresh()
        XCTAssertEqual(capsule.hintLabel.text, "Release to cancel")
        controller.armCancel(false)
        await controller.cancel()
        try await controller.begin(hold: false)
        capsule.refresh()
        XCTAssertEqual(capsule.hintLabel.text, "Tap the microphone to finish")
        await controller.cancel()
    }

    func testTheWaveformCapsuleUsesTheClampedPillRadiusAndFitsItsContent() async throws {
        let (capsule, controller, _) = try await recordingCapsule()
        capsule.translatesAutoresizingMaskIntoConstraints = false
        let host = UIViewController()
        host.view.addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.centerXAnchor.constraint(equalTo: host.view.centerXAnchor),
            capsule.leadingAnchor.constraint(greaterThanOrEqualTo: host.view.leadingAnchor, constant: 16),
            capsule.trailingAnchor.constraint(lessThanOrEqualTo: host.view.trailingAnchor, constant: -16)
        ])
        HostRender.host(host, size: HostRender.Device.iPhone.size)
        host.view.layoutIfNeeded()
        let height = capsule.bounds.height
        XCTAssertGreaterThan(height, 0)
        // R3a: the shared glass capsule; with the waveform and hint it is taller than 44, so the radius is clamped.
        XCTAssertTrue((capsule.surface as AnyObject) is ShinCapsuleSurface)
        XCTAssertGreaterThanOrEqual(height, ShinCapsuleSurface.minimumHeight)
        XCTAssertEqual(ShinGlass.effectiveCornerRadius(of: capsule.surface.glassView), min(CGFloat(ShinRadius.sheet), height / 2), accuracy: 0.5)
        if capsule.surface.isOpaqueFallback { XCTAssertEqual(capsule.surface.glassView.layer.cornerCurve, .continuous) }
        XCTAssertLessThanOrEqual(capsule.bounds.width, VoiceCapsuleView.maxWidth + 0.5)
        await controller.cancel()
    }

    func testCapsuleIsCentredAboveTheKeyBarOnThePage() async throws {
        let (capsule, controller, _) = try await recordingCapsule()
        let page = try PageFixtures.page()
        PageFixtures.host(page, device: .iPhone)
        page.showVoiceCapsule(capsule)
        PageFixtures.settle(page.view)

        let frame = PageFixtures.frame(of: capsule, in: page)
        let keyBar = PageFixtures.frame(of: page.keyBar, in: page)
        XCTAssertEqual(frame.midX, page.view.bounds.midX, accuracy: 0.5)
        XCTAssertEqual(frame.maxY, keyBar.minY - VoiceCapsuleView.keyBarSpacing, accuracy: 0.5)
        XCTAssertLessThanOrEqual(frame.width, VoiceCapsuleView.maxWidth + 0.5)
        XCTAssertGreaterThanOrEqual(frame.minX, 0)
        XCTAssertLessThanOrEqual(frame.maxX, page.view.bounds.width)
        XCTAssertFalse(capsule.isHidden)

        page.hideVoiceCapsule(animated: false)
        XCTAssertTrue(capsule.isHidden)
        await controller.cancel()
    }

    func testTheCapsuleIsNotOneAccessibilityElementSoItsButtonsStayReachable() async throws {
        let (capsule, controller, _) = try await recordingCapsule()
        capsule.refresh()
        XCTAssertFalse(capsule.isAccessibilityElement)
        XCTAssertTrue(capsule.hintLabel.isAccessibilityElement)
        XCTAssertTrue(capsule.hintLabel.accessibilityTraits.contains(.updatesFrequently))
        XCTAssertEqual(capsule.hintLabel.accessibilityLabel, "Recording. Release to finish · slide up to cancel")
        XCTAssertTrue(capsule.cancelButton.isAccessibilityElement)
        await controller.cancel()
    }

    /// PW-7: the 2 Hz clock ticker ran whenever the capsule was in a window, hidden or not. It must exist only
    /// while the capsule is visible and actually recording, and stop the moment either stops being true.
    func testTickerNilAfterHide() async throws {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        let capsule = VoiceCapsuleView(theme: .shinphonyDark, controller: controller)

        try await controller.begin(hold: true)
        capsule.updateTicker(attached: true)
        XCTAssertNotNil(capsule.ticker, "a visible recording capsule keeps its clock ticker")

        capsule.isHidden = true
        XCTAssertNil(capsule.ticker, "hiding the capsule stops the ticker")

        capsule.isHidden = false
        XCTAssertNotNil(capsule.ticker, "showing it again restarts the ticker while recording")

        await controller.cancel()
        capsule.refresh()
        XCTAssertNil(capsule.ticker, "leaving the recording phase stops the ticker")
    }

    func testCapsuleHidesThePartialLineUntilThereIsText() async throws {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        try await controller.begin(hold: true)
        let capsule = VoiceCapsuleView(theme: .shinphonyDark, controller: controller)
        capsule.refresh()
        XCTAssertTrue(capsule.partialLabel.isHidden)
        await controller.cancel()
    }
}
#endif
