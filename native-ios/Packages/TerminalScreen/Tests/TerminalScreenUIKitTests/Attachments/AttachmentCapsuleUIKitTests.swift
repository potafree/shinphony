#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import TerminalScreen

/// NR-52b: the capsule's geometry and stages on the terminal page, plus the
/// reference insert seam (no Enter).
@MainActor
final class AttachmentCapsuleUIKitTests: XCTestCase {
    private func longName() -> String {
        String(repeating: "very-long-recording-name-", count: 6) + "final.mp4"
    }

    private func uploadingState() -> AttachmentCapsuleState {
        let batch = AttachmentUploadBatch(
            count: 3, preparingLabel: "Preparing 3 files", preparingDetail: nil,
            names: [longName(), "shot-2.png", "shot-3.png"])
        batch.phase = .uploading
        batch.index = 2
        batch.totalBytes = 12 << 20
        batch.sentBytes = 5 << 20
        return .forBatch(batch)
    }

    func testTheCapsuleIsCentredAboveTheKeyBarAndAtMost360PointsWide() throws {
        for device in [HostRender.Device.iPhone, .iPad] {
            let page = PageFixtures.host(try PageFixtures.page(device: device), device: device)
            page.showAttachmentCapsule(uploadingState())
            PageFixtures.settle(page.view)

            let frame = PageFixtures.frame(of: page.attachmentCapsule, in: page)
            let keyBar = PageFixtures.frame(of: page.keyBar, in: page)
            let topBar = PageFixtures.frame(of: page.topBar, in: page)
            let label = device.name
            XCTAssertLessThanOrEqual(frame.width, AttachmentUploadCapsuleView.maxWidth + 0.5, label)
            XCTAssertGreaterThanOrEqual(frame.width, AttachmentUploadCapsuleView.minimumWidth, label)
            XCTAssertEqual(frame.midX, page.view.bounds.midX, accuracy: 0.5, label)
            XCTAssertEqual(frame.maxY, keyBar.minY - AttachmentUploadCapsuleView.keyBarSpacing, accuracy: 0.5, label)
            XCTAssertGreaterThan(frame.minY, topBar.maxY, label)
            XCTAssertLessThanOrEqual(frame.maxY, keyBar.minY, label)
            XCTAssertGreaterThanOrEqual(frame.minX, 0, label)
            XCTAssertLessThanOrEqual(frame.maxX, page.view.bounds.width, label)
            XCTAssertGreaterThanOrEqual(frame.height, ShinHitSize.touch, label)
            XCTAssertFalse(page.attachmentCapsule.isHidden, label)
        }
    }

    func testTheCancelButtonIsOfferedWhileUploadingWithAFortyFourPointTarget() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        var cancels = 0
        page.onAttachmentCancel = { cancels += 1 }
        page.showAttachmentCapsule(uploadingState())
        PageFixtures.settle(page.view)

        let capsule = page.attachmentCapsule
        XCTAssertFalse(capsule.cancelButton.isHidden)
        XCTAssertFalse(capsule.cancelButton.isEnabled == false)
        XCTAssertGreaterThanOrEqual(capsule.cancelButton.bounds.width, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(capsule.cancelButton.bounds.height, ShinHitSize.touch)
        XCTAssertEqual(capsule.primaryLabel.text, "Uploading 2 of 3")
        XCTAssertEqual(capsule.detailLabel.text, "5 of 12 MB")

        capsule.cancelButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(cancels, 1)
    }

    /// BL-3: the indeterminate ring's repeating CAAnimation kept running while the capsule was hidden.
    func testTheTurningRingStopsWhileTheCapsuleIsHidden() {
        let capsule = AttachmentUploadCapsuleView(theme: .shinphonyDark)
        capsule.apply(.init(stage: .preparing, primary: "Preparing", detail: nil, detailIsName: false, progress: nil))
        XCTAssertTrue(capsule.ring.isSpinning, "the indeterminate ring turns")

        capsule.isHidden = true
        XCTAssertFalse(capsule.ring.isSpinning, "hiding the capsule stops the ring")

        capsule.isHidden = false
        XCTAssertTrue(capsule.ring.isSpinning, "showing it again resumes the ring")
    }

    func testSuccessClosesTheRingIntoACheckAndDropsTheCancelButton() {
        let capsule = AttachmentUploadCapsuleView(theme: .shinphonyDark)
        capsule.apply(.init(
            stage: .uploading, primary: "Uploading 2 of 3", detail: "5 of 12 MB",
            detailIsName: false, progress: 0.42))
        XCTAssertEqual(capsule.ring.mode, .progress(0.42))
        XCTAssertFalse(capsule.cancelButton.isHidden)

        capsule.apply(.init(
            stage: .done, primary: "Uploaded 3 files", detail: nil,
            detailIsName: false, progress: 1))
        XCTAssertEqual(capsule.ring.mode, .check)
        XCTAssertTrue(capsule.cancelButton.isHidden)
        XCTAssertEqual(capsule.primaryLabel.text, "Uploaded 3 files")
    }

    func testPreparingTurnsTheRingAndOffersCancel() {
        let capsule = AttachmentUploadCapsuleView(theme: .shinphonyDark)
        capsule.apply(.init(
            stage: .preparing, primary: "Preparing 3 files", detail: nil,
            detailIsName: false, progress: nil))
        XCTAssertEqual(capsule.ring.mode, .indeterminate)
        XCTAssertFalse(capsule.cancelButton.isHidden)
    }

    func testCancelAndFailureHideTheRing() {
        for stage in [AttachmentCapsuleStage.cancelled, .failed] {
            let capsule = AttachmentUploadCapsuleView(theme: .shinphonyDark)
            capsule.apply(.init(
                stage: stage, primary: stage == .cancelled ? "Upload cancelled" : "Upload failed",
                detail: "disk full", detailIsName: false, progress: nil))
            XCTAssertEqual(capsule.ring.mode, .hidden, "\(stage)")
            XCTAssertTrue(capsule.cancelButton.isHidden, "\(stage)")
            XCTAssertEqual(capsule.detailLabel.text, "disk full", "\(stage)")
        }
    }

    func testHidingTheCapsuleRemovesItWithoutAnimation() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        page.showAttachmentCapsule(uploadingState())
        PageFixtures.settle(page.view)
        XCTAssertFalse(page.attachmentCapsule.isHidden)
        page.hideAttachmentCapsule(animated: false)
        XCTAssertTrue(page.attachmentCapsule.isHidden)
    }

    func testInsertingAReferenceSendsItWithoutEnter() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        var sent: [Data] = []
        page.bridge.controller.onSend = { sent.append($0) }
        let reference = "Please inspect this image: `/home/alice/shinphony-1-1-a.png`"
        page.insertAttachmentReference(reference)
        XCTAssertEqual(sent.count, 1)
        let text = String(decoding: sent[0], as: UTF8.self)
        XCTAssertEqual(text, reference)
        XCTAssertFalse(text.contains("\n") || text.contains("\r"))
    }

    func testTheQualitySheetShowsTheEstimateAndRemembersTheChoice() {
        let offer = AttachmentQualityOffer(stored: .smaller, videoSizeLine: "20 MB → about 7 MB", fileCount: 2)
        let sheet = AttachmentQualitySheetViewController(theme: .shinphonyDark, offer: offer)
        HostRender.host(sheet, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(sheet.selection, .smaller)
        XCTAssertEqual(sheet.qualityControl.selectedSegmentIndex, 0)
        XCTAssertEqual(sheet.videoLabel.text, "20 MB → about 7 MB")
        XCTAssertFalse(sheet.videoLabel.isHidden)

        sheet.choose(.original)
        XCTAssertEqual(sheet.selection, .original)
        XCTAssertEqual(sheet.qualityControl.selectedSegmentIndex, 1)
    }

    func testTheQualitySheetHasNoEstimateLineWhenThereIsNone() {
        let sheet = AttachmentQualitySheetViewController(
            theme: .shinphonyDark,
            offer: AttachmentQualityOffer(stored: .smaller, videoSizeLine: nil, fileCount: 1))
        HostRender.host(sheet, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertTrue(sheet.videoLabel.isHidden)
        XCTAssertEqual(sheet.selection, .smaller)
    }
}
#endif
