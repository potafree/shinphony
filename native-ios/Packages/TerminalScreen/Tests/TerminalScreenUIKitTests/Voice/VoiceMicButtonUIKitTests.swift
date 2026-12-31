#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-53b moved cases 2–3: the key-bar microphone. Hold starts, release
/// finishes, a tap toggles, dragging up cancels; it is a labelled button with
/// a hint, a 44 pt target and no tooltip on the press-and-hold control (R07).
@MainActor
final class VoiceMicButtonUIKitTests: XCTestCase {
    func testHoldStartsReleaseFinishesTapTogglesAndDragUpCancels() async throws {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        var events: [String] = []
        let button = VoiceMicButton(theme: .shinphonyDark, controller: controller)
        button.onHoldStart = { events.append("hold") }
        button.onRelease = { events.append(controller.cancelArmed ? "cancel" : "release") }
        button.onTap = { events.append("tap") }
        button.frame = CGRect(x: 0, y: 0, width: 52, height: 48)
        button.layoutIfNeeded()

        button.tapForTesting()
        XCTAssertEqual(events, ["tap"])

        button.beginHoldForTesting()
        XCTAssertEqual(events.last, "hold")
        button.endHoldForTesting()
        XCTAssertEqual(events.last, "release")

        button.beginHoldForTesting()
        button.updateHoldForTesting(translationY: -(VoiceMicButton.cancelDistance + 10))
        XCTAssertTrue(controller.cancelArmed)
        button.endHoldForTesting()
        XCTAssertEqual(events.last, "cancel")
        XCTAssertEqual(VoiceMicButton.holdDelay, 0.22, accuracy: 0.001)
        XCTAssertEqual(button.longPressDuration, VoiceMicButton.holdDelay, accuracy: 0.001)
        await controller.cancel()
    }

    func testMicSemanticsLabelsTheButtonAndItsHintWithoutATooltip() throws {
        let controller = VoiceFixtures.controller(recorder: FakeVoiceRecorder())
        let button = VoiceMicButton(theme: .shinphonyDark, controller: controller)
        XCTAssertTrue(button.isAccessibilityElement)
        XCTAssertEqual(button.accessibilityLabel, "Voice input")
        XCTAssertEqual(button.accessibilityHint, "Tap to start dictating; tap again to finish, or hold to talk.")
        XCTAssertTrue(button.accessibilityTraits.contains(.button))
        XCTAssertTrue(button.accessibilityTraits.contains(.notEnabled) == false)
        #if targetEnvironment(macCatalyst)
        XCTAssertNil(button.toolTip, "R07: no tooltip on the press-and-hold microphone")
        #endif

        let page = try PageFixtures.page()
        page.keyBar.setVoiceButton(button)
        _ = PageFixtures.host(page, device: .iPhone)
        let frame = PageFixtures.frame(of: button, in: page)
        XCTAssertGreaterThanOrEqual(frame.width, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(frame.height, ShinHitSize.touch)
        XCTAssertLessThanOrEqual(frame.maxX, page.view.bounds.width + 0.5)
        XCTAssertGreaterThanOrEqual(frame.minX, 0)
    }

    func testTheMicIsTheOnlyAccentControlAndReflectsThePhase() async throws {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        let button = VoiceMicButton(theme: .shinphonyDark, controller: controller)
        XCTAssertEqual(button.circleView.backgroundColor, ShinTheme.shinphonyDark.accentSubtle.uiColor)
        try await controller.begin(hold: true)
        button.refreshAppearance()
        XCTAssertEqual(button.circleView.backgroundColor, ShinTheme.shinphonyDark.accent.uiColor)
        XCTAssertEqual(button.accessibilityLabel, "Stop voice input")
        await controller.cancel()
        button.refreshAppearance()
        XCTAssertEqual(button.circleView.backgroundColor, ShinTheme.shinphonyDark.accentSubtle.uiColor)
    }
}
#endif
