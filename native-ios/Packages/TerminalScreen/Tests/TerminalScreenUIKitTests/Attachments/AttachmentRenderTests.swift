#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-52b tier A: Dark and Light × quality sheet, uploading capsule, success
/// checkmark. Renders are written only when HOSTRENDER_OUT is set.
@MainActor
final class AttachmentRenderTests: XCTestCase {
    private func uploading() -> AttachmentCapsuleState {
        let batch = AttachmentUploadBatch(
            count: 3, preparingLabel: "Preparing 3 files", preparingDetail: nil,
            names: ["IMG_4021.heic", "recording.mp4", "shot-3.png"])
        batch.phase = .uploading
        batch.index = 2
        batch.totalBytes = 12 << 20
        batch.sentBytes = 5 << 20
        return .forBatch(batch)
    }

    private func page(themeIndex: Int) throws -> (TerminalPageViewController, HostRender.Theme) {
        let (_, theme, terminalTheme, host) = PageFixtures.themes[themeIndex]
        let page = PageFixtures.host(
            try PageFixtures.page(theme: theme, terminalTheme: terminalTheme), device: .iPhone, theme: host)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        return (page, host)
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }

    func testHostRendersTheQualitySheetTheUploadingCapsuleAndSuccess() throws {
        var written: [String] = []
        let states: [(String, AttachmentCapsuleState)] = [
            ("uploading", uploading()),
            ("success", .init(
                stage: .done, primary: "Uploaded 3 files", detail: nil,
                detailIsName: false, progress: 1))
        ]
        for themeIndex in PageFixtures.themes.indices {
            let themeName = PageFixtures.themes[themeIndex].name
            let theme = PageFixtures.themes[themeIndex].theme
            for (stateName, capsule) in states {
                let (page, host) = try page(themeIndex: themeIndex)
                let overlay = try PageFixtures.overlayTerminal(page)
                defer { overlay.removeFromSuperview() }
                page.showAttachmentCapsule(capsule)
                PageFixtures.settle(page.view)
                let data = try HostRender.png(of: page, size: HostRender.Device.iPhone.size, theme: host)
                written.append(try write(data, name: "nr52b-\(stateName)-\(themeName)"))
            }

            let (page, host) = try page(themeIndex: themeIndex)
            let overlay = try PageFixtures.overlayTerminal(page)
            defer { overlay.removeFromSuperview() }
            let sheet = AttachmentQualitySheetViewController(
                theme: theme,
                offer: AttachmentQualityOffer(
                    stored: .smaller, videoSizeLine: "20 MB → about 7 MB", fileCount: 3))
            let preview = F6SheetScene(backdrop: page, sheet: sheet.makePresentation()) {
                sheet.fittingSheetHeight(width: $0)
            }
            let data = try HostRender.png(of: preview, size: HostRender.Device.iPhone.size, theme: host)
            written.append(try write(data, name: "nr52b-quality-\(themeName)"))
        }
        XCTAssertEqual(written.count, 6)
        XCTAssertEqual(Set(written).count, 6)
    }
}

#endif
