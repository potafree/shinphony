#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-53b tier A: Dark and Light × (recording capsule with live waveform and
/// text, transcript preview sheet) = 4 PNGs. Written only when HOSTRENDER_OUT
/// is set.
@MainActor
final class VoiceRenderTests: XCTestCase {
    private func recording(
        theme: ShinTheme, page: TerminalPageViewController
    ) async throws -> VoiceCapsuleView {
        let recorder = FakeVoiceRecorder()
        let controller = VoiceFixtures.controller(recorder: recorder)
        try await controller.begin(hold: true)
        for value in [0.18, 0.34, 0.22, 0.48, 0.62, 0.51, 0.73, 0.58, 0.86, 0.64, 0.4, 0.55, 0.7, 0.28, 0.44, 0.61] {
            recorder.emitLevel(value)
        }
        recorder.emitPartial("deploy the release branch to staging and ping me")
        await VoiceFixtures.settleAsync()
        let capsule = VoiceCapsuleView(theme: theme, controller: controller)
        page.keyBar.setVoiceButton(VoiceMicButton(theme: theme, controller: controller, prominent: true))
        page.showVoiceCapsule(capsule)
        PageFixtures.settle(page.view)
        return capsule
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }

    func testHostRendersTheRecordingCapsuleAndPreviewInBothThemes() async throws {
        var written: [String] = []
        for (themeName, theme, terminalTheme, host) in PageFixtures.themes {
            let page = PageFixtures.host(
                try PageFixtures.page(theme: theme, terminalTheme: terminalTheme), device: .iPhone, theme: host)
            page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            let overlay = try PageFixtures.overlayTerminal(page)
            let capsule = try await recording(theme: theme, page: page)
            let data = try HostRender.png(of: page, size: HostRender.Device.iPhone.size, theme: host)
            written.append(try write(data, name: "nr53b-capsule-\(themeName)"))
            overlay.removeFromSuperview()
            capsule.removeFromSuperview()
        }

        for (themeName, theme, terminalTheme, host) in PageFixtures.themes {
            let page = PageFixtures.host(
                try PageFixtures.page(theme: theme, terminalTheme: terminalTheme), device: .iPhone, theme: host)
            page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            let overlay = try PageFixtures.overlayTerminal(page)
            let preview = VoicePreviewSheetViewController(
                theme: theme,
                result: VoiceFixtures.result(
                    original: "deploy the release branch to staging and ping me",
                    text: "Deploy the release branch to staging and ping me.",
                    style: VoiceSettings.builtInStyles[1],
                    settings: VoiceFixtures.settings(post: true)),
                service: FakeVoiceService(),
                target: "Mac mini · shell",
                onInsert: { _, _ in nil })
            let scene = F6SheetScene(backdrop: page, sheet: preview.makePresentation()) {
                preview.fittingSheetHeight(width: $0)
            }
            let data = try HostRender.png(of: scene, size: HostRender.Device.iPhone.size, theme: host)
            written.append(try write(data, name: "nr53b-preview-\(themeName)"))
            overlay.removeFromSuperview()
        }
        XCTAssertEqual(written.count, 4)
        XCTAssertEqual(Set(written).count, 4)
    }

    /// #890 Tier A renders: iPad 13" portrait + landscape, iPhone, and AX3 × Dark & Light
    /// rendered using the production `makePresentation()` + `fittingSheetHeight(width:)`.
    func testHostRendersVoicePreviewFormSheetAcrossIPadIPhoneAndAX3() throws {
        let iPadPortrait = HostRender.Device(name: "ipad-portrait", size: CGSize(width: 1024, height: 1366))
        let iPadLandscape = HostRender.Device(name: "ipad-landscape", size: CGSize(width: 1366, height: 1024))
        let iPhone = HostRender.Device.iPhone
        let opaqueGlass = ShinGlassEnvironment(
            glassAvailable: false, reduceTransparency: false, increaseContrast: false)

        var written: [String] = []
        let variants: [(label: String, device: HostRender.Device, category: UIContentSizeCategory,
                        settings: VoiceSettings, text: String, note: String)] = [
            ("ipad-portrait-short", iPadPortrait, .large, VoiceSettings(),
             "Add a search box to the notes page and keep the tests passing", ""),
            ("ipad-landscape-short", iPadLandscape, .large, VoiceSettings(),
             "Add a search box to the notes page and keep the tests passing", ""),
            ("ipad-portrait-styled", iPadPortrait, .large, VoiceFixtures.settings(post: true),
             "Deploy the release branch to staging and ping me when the build is green.", ""),
            ("iphone-short", iPhone, .large, VoiceSettings(),
             "Add a search box to the notes page and keep the tests passing", ""),
            ("ipad-portrait-ax3", iPadPortrait, .accessibilityExtraExtraExtraLarge,
             VoiceFixtures.settings(post: true),
             "Add a search box to the notes page and keep the tests passing", ""),
            ("iphone-ax3", iPhone, .accessibilityExtraExtraExtraLarge,
             VoiceFixtures.settings(post: true),
             "Add a search box to the notes page and keep the tests passing", ""),
        ]

        for (themeName, theme, terminalTheme, host) in PageFixtures.themes {
            for variant in variants {
                let page = PageFixtures.host(
                    try PageFixtures.page(theme: theme, terminalTheme: terminalTheme),
                    device: variant.device, theme: host)
                page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
                let overlay = try PageFixtures.overlayTerminal(page)
                let style = variant.settings.availableStyles.first ?? VoiceSettings.builtInStyles[0]
                let preview = VoicePreviewSheetViewController(
                    theme: theme,
                    result: VoiceResult(
                        original: variant.text, text: variant.text, style: style,
                        settings: variant.settings, note: variant.note),
                    service: FakeVoiceService(),
                    target: "Production · fieldnotes",
                    glassEnvironment: opaqueGlass,
                    onInsert: { _, _ in nil })
                let scene = F6SheetScene(backdrop: page, sheet: preview.makePresentation()) {
                    preview.fittingSheetHeight(width: $0)
                }
                let data = try HostRender.png(
                    of: scene, size: variant.device.size, theme: host, contentSizeCategory: variant.category)
                written.append(try write(data, name: "voice-sheet-\(variant.label)-\(themeName)"))
                overlay.removeFromSuperview()
            }
        }
        XCTAssertEqual(written.count, 12)
        XCTAssertEqual(Set(written).count, 12)
    }
}

#endif
