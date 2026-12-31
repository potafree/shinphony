#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import TerminalScreen

/// TF237 PR-B tier A: the composer with an uploading and a ready thumbnail
/// chip plus the local-thumbnail upload capsule, on iPhone and iPad, dark and
/// light, at large and AX3 text. Renders are written only with HOSTRENDER_OUT.
@MainActor
final class ComposerAttachRenderTests: XCTestCase {
    private func solidImage(_ color: UIColor, _ size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }

    func testHostRendersComposerAttachmentTrayOnBothDevicesThemesAndSizes() throws {
        let uploadingImage = solidImage(.systemTeal, CGSize(width: 64, height: 64))
        let readyImage = solidImage(.systemOrange, CGSize(width: 64, height: 64))
        let uploadingData = uploadingImage.pngData()!
        let readyData = readyImage.pngData()!

        var written: [String] = []
        for device in [HostRender.Device.iPhone, .iPad] {
            for (themeName, theme, terminalTheme, host) in PageFixtures.themes {
                for (sizeName, category) in [("large", UIContentSizeCategory.large),
                                             ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    let page = PageFixtures.host(
                        try PageFixtures.page(theme: theme, terminalTheme: terminalTheme, device: device),
                        device: device, theme: host, category: category)
                    page.onComposerAttach = {}
                    page.showComposer()
                    page.composerView.setText("Fix login")
                    page.stageComposerAttachment(
                        id: "uploading", displayName: "IMG_1.png", thumbnailData: uploadingData)
                    page.stageComposerAttachment(
                        id: "ready", displayName: "shot.png", thumbnailData: readyData)
                    page.updateComposerAttachmentProgress(id: "uploading", progress: 0.42)
                    page.completeComposerAttachment(
                        id: "ready", remoteReference: "Please inspect this image: `~/shot.png`")
                    page.showAttachmentCapsule(.init(
                        stage: .uploading, primary: "Uploading 1 of 2", detail: "IMG_1.png",
                        detailIsName: true, progress: 0.42, thumbnailData: uploadingData))
                    PageFixtures.settle(page.view)
                    let render = ComposerRenderRig.make(page: page, device: device)
                    let data = try HostRender.png(of: render, size: device.size, theme: host)
                    written.append(try write(
                        data, name: "composer-attach-\(device.name)-\(themeName)-\(sizeName)"))
                }
            }
        }
        XCTAssertEqual(written.count, 8)
        XCTAssertEqual(Set(written).count, 8)
    }
}
#endif
