#if canImport(UIKit)
import AppCoreTesting
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import TerminalScreen

/// TF237 PR-B (Demand A1): the composer owns its own attach button (the key
/// bar is hidden while composing) and stages a local-thumbnail chip whose body
/// previews locally and whose × removes it.
@MainActor
final class ComposerAttachmentTrayUIKitTests: XCTestCase {
    static func solidImage(color: UIColor, size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testComposerShowsAttachButtonStagedThumbnailChipAndRemoveAction() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        page.onComposerAttach = {}
        page.showComposer()
        PageFixtures.settle(page.view)

        // Composer owns input: the key bar is hidden, the attach button is live.
        XCTAssertTrue(page.keyBar.isHidden)
        let attach = page.composerView.attachButton
        XCTAssertFalse(attach.isHidden)
        XCTAssertGreaterThanOrEqual(attach.bounds.width, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(attach.bounds.height, ShinHitSize.touch)
        XCTAssertEqual(attach.accessibilityIdentifier, "composer.attach")

        // A staged chip shows the local bytes immediately: 0 network latency.
        let data = Self.solidImage(color: .systemRed, size: CGSize(width: 40, height: 40)).pngData()!
        page.stageComposerAttachment(id: "a1", displayName: "shot.png", thumbnailData: data)
        PageFixtures.settle(page.view)
        XCTAssertFalse(page.composerView.attachmentTrayScrollView.isHidden)
        let chip = page.composerView.attachmentTrayStack.arrangedSubviews.first as? ComposerAttachmentChipView
        XCTAssertNotNil(chip)
        XCTAssertEqual(chip?.thumbnailImageView.image?.size.width, 40)
        XCTAssertEqual(chip?.nameLabel.text, "shot.png")

        // Tap the body -> local preview request; × -> remove (and the page notifies the host).
        var previews: [String] = []
        page.composerView.onPreviewAttachment = { previews.append($0.id) }
        var removed: [String] = []
        page.onComposerAttachmentRemove = { removed.append($0) }
        chip?.previewButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(previews, ["a1"])
        chip?.removeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(removed, ["a1"])
        XCTAssertTrue(page.composerStagedAttachments.isEmpty)
        XCTAssertTrue(page.composerView.attachmentTrayScrollView.isHidden)
    }

    /// Removing a ready chip must not cancel an unrelated upload; only an
    /// uploading chip cancels, and cancelling a batch drops just the
    /// uploading chips (never the ready ones).
    func testRemovingAReadyChipDoesNotCancelUploadAndUploadingOnlyRemovalKeepsReady() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        page.showComposer()
        page.stageComposerAttachment(id: "ready", displayName: "a.png", thumbnailData: nil)
        page.completeComposerAttachment(id: "ready", remoteReference: "ref-a")
        page.stageComposerAttachment(id: "uploading", displayName: "b.png", thumbnailData: nil)
        var removed: [String] = []
        page.onComposerAttachmentRemove = { removed.append($0) }
        PageFixtures.settle(page.view)

        func chip(named name: String) -> ComposerAttachmentChipView? {
            page.composerView.attachmentTrayStack.arrangedSubviews
                .compactMap { $0 as? ComposerAttachmentChipView }
                .first { $0.nameLabel.text == name }
        }

        // Removing the ready chip: no cancel, the uploading chip is untouched.
        chip(named: "a.png")?.removeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(removed, [])
        XCTAssertEqual(page.composerStagedAttachments.map(\.id), ["uploading"])

        // Cancelling a batch removes the uploading chip only.
        page.stageComposerAttachment(id: "ready2", displayName: "c.png", thumbnailData: nil)
        page.completeComposerAttachment(id: "ready2", remoteReference: "ref-c")
        page.removeComposerUploadingAttachments()
        XCTAssertEqual(page.composerStagedAttachments.map(\.id), ["ready2"])
        XCTAssertEqual(removed, [])

        // Removing an uploading chip does ask the host to cancel.
        page.stageComposerAttachment(id: "uploading2", displayName: "d.png", thumbnailData: nil)
        PageFixtures.settle(page.view)
        chip(named: "d.png")?.removeButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(removed, ["uploading2"])
        XCTAssertEqual(page.composerStagedAttachments.map(\.id), ["ready2"])
    }

    /// Reconnecting while the composer is hidden rotates the connection token;
    /// reopening must rebuild the model so a send is not refused forever.
    func testComposerRecreatesModelWhenConnectionTokenRotates() async throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let recorder = RecordingSessionTerminal()
        page.attach(recorder)
        await page.bridge.flush()
        let staleToken = page.composerConnectionToken

        page.showComposer()
        page.stageComposerAttachment(id: "r", displayName: "a.png", thumbnailData: nil)
        page.completeComposerAttachment(
            id: "r", remoteReference: "Please inspect this image: `~/a.png`")
        page.hideComposer()

        // Reconnect the same session: the page rotates its connection token.
        page.attach(recorder)
        await page.bridge.flush()
        XCTAssertNotEqual(page.composerConnectionToken, staleToken)

        page.showComposer()
        page.performComposerSend()
        await page.bridge.flush()
        let sent = await recorder.sent
        let controls = await recorder.controls
        let written = sent.joined() + controls.map { String(decoding: $0, as: UTF8.self) }.joined()
        XCTAssertTrue(written.contains("Please inspect this image: `~/a.png`"), written)
        XCTAssertTrue(page.composerStagedAttachments.isEmpty)
    }

    /// The chip ring is white on a dark scrim so it reads on any photo; a ready
    /// chip keeps a compact scrim behind the check and shows the photo.
    func testChipUsesWhiteRingAndScrimOnAnyPhoto() {
        let uploading = ComposerStagedAttachment(id: "x", displayName: "a.png")
        let chip = ComposerAttachmentChipView(theme: .shinphonyDark, attachment: uploading)
        XCTAssertEqual(chip.ring.color, .white)
        XCTAssertFalse(chip.scrimView.isHidden)
        XCTAssertTrue(chip.readyBadge.isHidden)

        chip.apply(ComposerStagedAttachment(
            id: "x", displayName: "a.png", state: .ready(remoteReference: "ref")))
        XCTAssertTrue(chip.scrimView.isHidden)
        XCTAssertFalse(chip.readyBadge.isHidden)
        XCTAssertEqual(chip.ring.mode, .check)

        chip.apply(ComposerStagedAttachment(
            id: "x", displayName: "a.png", state: .failed(message: "no")))
        XCTAssertFalse(chip.scrimView.isHidden)
        XCTAssertTrue(chip.readyBadge.isHidden)
    }
}
#endif
