#if canImport(UIKit)
import AppCore
import Foundation
import HostRender
import ShinDesign
import ShinFiles
import ShinModels
import ShinVoice
import TerminalCore
import TerminalRenderer
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func makePage(theme: ShinTheme = .shinphonyDark, terminalTheme: TerminalTheme = .builtIn(.shinphonyDark)) -> TerminalPageViewController {
        (try? PageFixtures.page(theme: theme, terminalTheme: terminalTheme)) ?? {
            fatalError("page fixture failed")
        }()
    }

    private func makeCapsule(theme: ShinTheme = .shinphonyDark) -> VoiceCapsuleView {
        let controller = VoiceFixtures.controller(recorder: FakeVoiceRecorder())
        return VoiceCapsuleView(theme: theme, controller: controller)
    }

    private func makePreview(theme: ShinTheme = .shinphonyDark) -> VoicePreviewSheetViewController {
        VoicePreviewSheetViewController(
            theme: theme,
            result: VoiceFixtures.result(
                original: "deploy the release branch to staging and ping me when the build is green",
                text: "Deploy the release branch to staging and ping me when the build is green.",
                style: VoiceSettings.builtInStyles[1],
                settings: VoiceFixtures.settings(post: true),
                note: "Polish timed out; showing the original transcript instead."),
            service: FakeVoiceService(),
            target: "Mac mini · shell with a longer session name",
            onInsert: { _, _ in nil })
    }

    func testTerminalScreensHaveNoAX3OrAX5Violations() {
        assertClean(AccessibilityAudit.matrix("terminal-page") {
            self.makePage()
        })
        assertClean(AccessibilityAudit.matrix("terminal-page-composer") {
            let page = self.makePage()
            page.showComposer()
            page.composerView.setText("git status --short\ngit diff --stat")
            return page
        })
        assertClean(AccessibilityAudit.matrix("terminal-page-voice-capsule") {
            let page = self.makePage()
            page.showVoiceCapsule(self.makeCapsule())
            return page
        })
        assertClean(AccessibilityAudit.matrix("terminal-page-attachment") {
            let page = self.makePage()
            let batch = AttachmentUploadBatch(
                count: 3, preparingLabel: "Preparing 3 files", preparingDetail: nil,
                names: ["IMG_4021.heic", "recording.mp4", "shot-3.png"])
            batch.phase = .uploading
            batch.index = 2
            batch.totalBytes = 12 << 20
            batch.sentBytes = 5 << 20
            page.showAttachmentCapsule(.forBatch(batch))
            return page
        })
        assertClean(AccessibilityAudit.matrix("terminal-voice-preview") {
            self.makePreview()
        })
        assertClean(AccessibilityAudit.matrix("terminal-attachment-picker") {
            AttachmentPickerSheetViewController(theme: .shinphonyDark, hasClipboardImage: true)
        })
        assertClean(AccessibilityAudit.matrix("terminal-attachment-quality") {
            AttachmentQualitySheetViewController(
                theme: .shinphonyDark,
                offer: AttachmentQualityOffer(
                    stored: .smaller, videoSizeLine: "20 MB → about 7 MB", fileCount: 3))
        })
        assertClean(AccessibilityAudit.matrix("terminal-command-output-setup") {
            CommandOutputSetupViewController(theme: .shinphonyDark) { _ in }
        })
    }

    func testKeyBarScreensHaveNoAX3OrAX5Violations() {
        let snapshot = KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue),
            customActions: [
                TerminalCustomAction(label: "Run deployment with extended production diagnostics",
                                     text: "make deploy-production-with-diagnostics")
            ])
        assertClean(AccessibilityAudit.matrix("terminal-keybar-settings") {
            let model = KeyBarSettingsModel(snapshot: snapshot)
            return KeyBarSettingsViewController(theme: .shinphonyDark, model: model)
        })
        assertClean(AccessibilityAudit.matrix("terminal-custom-action-editor") {
            let model = KeyBarSettingsModel(snapshot: snapshot)
            let vc = CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: nil)
            vc.reasonLabel.text = "Enter a name and the text to send."
            return vc
        })
    }

    func testHostRendersNR78AX3TerminalVoiceScenes() async throws {
        var written = 0
        for (themeName, theme, terminalTheme, host) in PageFixtures.themes {
            let page = PageFixtures.host(
                try PageFixtures.page(theme: theme, terminalTheme: terminalTheme), device: .iPhone, theme: host)
            page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            let overlay = try PageFixtures.overlayTerminal(page)
            let recorder = FakeVoiceRecorder()
            let controller = VoiceFixtures.controller(recorder: recorder)
            try await controller.begin(hold: true)
            recorder.emitPartial("deploy the release branch to staging")
            await VoiceFixtures.settleAsync()
            let capsule = VoiceCapsuleView(theme: theme, controller: controller)
            page.showVoiceCapsule(capsule)
            PageFixtures.settle(page.view)
            let png = try HostRender.png(
                of: page, size: HostRender.Device.iPhone.size, theme: host,
                contentSizeCategory: .accessibilityExtraLarge)
            XCTAssertGreaterThan(png.count, 5000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "nr78-terminal-voice-\(themeName)", to: directory)
                written += 1
            }
            overlay.removeFromSuperview()
            capsule.removeFromSuperview()
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
