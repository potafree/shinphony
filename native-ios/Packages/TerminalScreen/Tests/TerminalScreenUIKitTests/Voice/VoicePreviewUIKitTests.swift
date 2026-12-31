#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-53b moved cases 5–6: the transcript preview sheet. Editing, switching
/// styles re-processes from the cached original, Insert / Insert & Enter, and
/// no dictated text is lost when inserting fails.
@MainActor
final class VoicePreviewUIKitTests: XCTestCase {
    private func sheet(
        service: FakeVoiceService = FakeVoiceService(),
        settings: VoiceSettings = VoiceFixtures.settings(post: true),
        note: String = "",
        onInsert: @escaping (String, VoicePreviewAction) async -> String? = { _, _ in nil }
    ) -> VoicePreviewSheetViewController {
        VoicePreviewSheetViewController(
            theme: .shinphonyDark,
            result: VoiceFixtures.result(settings: settings, note: note),
            service: service,
            target: "Mac mini · shell",
            onInsert: onInsert)
    }

    func testPreviewEditsSwitchesStyleFromTheCachedOriginalAndInsertsWithEnter() async throws {
        let service = FakeVoiceService()
        var inserted: [(String, VoicePreviewAction)] = []
        let vc = sheet(service: service) { text, action in
            inserted.append((text, action))
            return nil
        }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.targetLabel.text, "Insert into Mac mini · shell")
        XCTAssertEqual(vc.textView.text, "raw text")

        await vc.selectStyle("polish")
        XCTAssertEqual(vc.textView.text, "POLISHED: raw text")
        XCTAssertEqual(service.postCalls, 1)
        XCTAssertEqual(vc.styleControl.selectedSegmentIndex, 1)
        await vc.selectStyle("raw")
        XCTAssertEqual(vc.textView.text, "raw text")
        XCTAssertEqual(vc.styleControl.selectedSegmentIndex, 0)
        await vc.selectStyle("polish")
        XCTAssertEqual(service.postCalls, 1, "switching back uses the cached result")

        vc.setTextForTesting("ls -la")
        await vc.insert(.insertAndEnter)
        XCTAssertEqual(inserted.count, 1)
        XCTAssertEqual(inserted.first?.0, "ls -la")
        XCTAssertEqual(inserted.first?.1, .insertAndEnter)
    }

    func testPreviewKeepsTheTextAndShowsTheInsertError() async throws {
        let vc = sheet(service: FakeVoiceService()) { _, _ in "Connection changed." }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertFalse(vc.stylesRow.isHidden, "post-processing styles are offered when configured")
        await vc.insert(.insert)
        XCTAssertEqual(vc.textView.text, "raw text", "the dictated text survives the failure")
        XCTAssertFalse(vc.noteLabel.isHidden)
        XCTAssertEqual(vc.noteLabel.text, "Connection changed.")
        XCTAssertEqual(vc.noteLabel.textColor, ShinTheme.shinphonyDark.error.uiColor)
    }

    func testPreviewHidesTheStyleBarWhenPostProcessingIsNotConfigured() throws {
        let vc = sheet(settings: VoiceSettings())
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(vc.stylesRow.isHidden)
        XCTAssertEqual(vc.styleControl.numberOfSegments, 0)
    }

    func testPreviewShowsTheProcessingNoteThatCameWithTheResult() throws {
        let vc = sheet(note: "Polish timed out; showing the original.")
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.noteLabel.text, "Polish timed out; showing the original.")
        XCTAssertFalse(vc.noteLabel.isHidden)
    }

    func testStyleFailureKeepsTheCurrentTextAndExplainsWhy() async throws {
        let service = FakeVoiceService()
        service.postError = VoiceServiceError("The provider rejected the key.")
        let vc = sheet(service: service)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        await vc.selectStyle("polish")
        XCTAssertEqual(vc.textView.text, "raw text")
        XCTAssertEqual(vc.noteLabel.text, "The provider rejected the key.")
        XCTAssertEqual(vc.currentStyleId, "polish")
    }

    func testControlsHaveFortyFourPointTargetsAndReadableLabels() throws {
        let vc = sheet()
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        for view in [vc.insertButton, vc.insertAndEnterButton] as [UIView] {
            XCTAssertGreaterThanOrEqual(view.bounds.height, ShinHitSize.touch, "\(type(of: view))")
            XCTAssertGreaterThanOrEqual(view.bounds.width, ShinHitSize.touch, "\(type(of: view))")
        }
        XCTAssertGreaterThanOrEqual(vc.styleControl.bounds.height, ShinHitSize.touch)
        XCTAssertEqual(vc.textView.isEditable, true)
        XCTAssertEqual(vc.insertButton.accessibilityLabel, "Insert")
        XCTAssertEqual(vc.insertAndEnterButton.accessibilityLabel, "Insert & Enter")
        XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.accessibilityLabel, "Discard")
    }

    func testCloseDiscardsWithoutInsertingAndFinishes() throws {
        var inserted = 0
        var finished = 0
        let vc = sheet(service: FakeVoiceService()) { _, _ in
            inserted += 1
            return nil
        }
        vc.onFinished = { finished += 1 }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.accessibilityLabel, "Discard")
        vc.discard()
        XCTAssertEqual(finished, 1)
        XCTAssertEqual(inserted, 0)
        XCTAssertEqual(vc.textView.text, "raw text", "discard never touches the transcript")
    }

    func testButtonsRowHasOneBottomConstraintAtTheSafeArea() throws {
        let vc = sheet()
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        let bottomConstraints = vc.view.constraints.filter {
            ($0.firstItem as? UIView) === vc.buttonsRow && $0.firstAttribute == .bottom
        }
        XCTAssertEqual(bottomConstraints.count, 1, "only the buttonsBottom constraint may be active")
        XCTAssertTrue(bottomConstraints.first?.secondItem === vc.view.safeAreaLayoutGuide)
    }

    func testThePreviewControllerDeallocatesWhenItIsNotPresented() throws {
        weak var weakSheet: VoicePreviewSheetViewController?
        autoreleasepool {
            let vc = sheet()
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            weakSheet = vc
        }
        XCTAssertNil(weakSheet)
    }
}
#endif
