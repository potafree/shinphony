import Foundation
import ShinFiles
import XCTest
@testable import TerminalScreen

/// F6b (#758): "Edit an image" in the attach menu. One still image is picked,
/// edited, and the edited bytes are what the upload gets; Cancel uploads
/// nothing. Ported intent of `flutter_test/screenshot_attachment_test.dart`.
@MainActor
final class ImageEditFlowTests: XCTestCase {
    final class Recorder {
        var events: [String] = []
        var plans: [AttachmentUploadPlan] = []
        var notices: [String] = []
        var edited: [AttachmentInput] = []
        var inserted: [String] = []
    }

    private let original = AttachmentInput(
        data: Data(repeating: 7, count: 2048), name: "IMG_0042.heic", mimeType: "image/heic")

    private func store() -> AttachmentQualityStore {
        let name = "f6b-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AttachmentQualityStore(defaults: defaults)
    }

    private func flow(
        _ recorder: Recorder, picked: [AttachmentInput],
        edit: @escaping @MainActor (AttachmentInput) async -> AttachmentInput?
    ) -> TerminalAttachmentFlow {
        TerminalAttachmentFlow(dependencies: .init(
            requestAccess: { true },
            presentPicker: { _ in .editImage },
            pick: { source in
                recorder.events.append("pick-\(source.rawValue)")
                return picked
            },
            presentQuality: { _ in
                recorder.events.append("quality")
                return .smaller
            },
            editImage: { input in
                recorder.events.append("edit")
                recorder.edited.append(input)
                return await edit(input)
            },
            runUpload: { plan, _ in
                recorder.events.append("upload")
                recorder.plans.append(plan)
                return .inserted(references: "`/tmp/a.png`", remotePaths: ["/tmp/a.png"])
            },
            insert: { recorder.inserted.append($0) },
            notice: { recorder.notices.append($0) },
            hold: { _ in },
            compressionAvailable: true,
            qualityStore: store()))
    }

    func testTheMenuOffersEditAnImageAfterThePhotoChoice() {
        let items = AttachmentPickerMenu.items(hasClipboardImage: true)
        XCTAssertEqual(items.map(\.source), [.clipboardImage, .photos, .editImage, .files])
        let item = items[2]
        XCTAssertEqual(item.title, "Edit an image")
        XCTAssertEqual(item.detail, "Crop or mark up one image, then upload")
        XCTAssertTrue(AttachmentPickerSource.editImage.smallerAllowed)
    }

    func testTheEditedBytesAreUploadedNotTheOriginal() async {
        let recorder = Recorder()
        let editedData = Data(repeating: 9, count: 512)
        let flow = flow(recorder, picked: [original]) { input in
            AttachmentInput(data: editedData, name: ImageEditRules.editedName(for: input.name), mimeType: "image/png")
        }
        await flow.attach(root: "/home/alice", hostName: "Mac mini")
        XCTAssertEqual(recorder.events, ["pick-editImage", "edit", "quality", "upload"])
        XCTAssertEqual(recorder.edited.first?.data, original.data, "the editor gets the picked image")
        let uploaded = recorder.plans.first?.files ?? []
        XCTAssertEqual(uploaded.count, 1)
        XCTAssertEqual(uploaded.first?.data, editedData)
        XCTAssertNotEqual(uploaded.first?.data, original.data)
        XCTAssertEqual(uploaded.first?.name, "IMG_0042-edited.png")
        XCTAssertEqual(uploaded.first?.mimeType, "image/png")
        XCTAssertEqual(recorder.plans.first?.quality, .smaller, "the usual size choice still applies")
        XCTAssertEqual(recorder.inserted, ["`/tmp/a.png`"])
    }

    func testCancellingTheEditorUploadsNothing() async {
        let recorder = Recorder()
        let flow = flow(recorder, picked: [original]) { _ in nil }
        await flow.attach(root: "/home/alice")
        XCTAssertEqual(recorder.events, ["pick-editImage", "edit"])
        XCTAssertTrue(recorder.plans.isEmpty)
        XCTAssertTrue(recorder.inserted.isEmpty)
        XCTAssertTrue(recorder.notices.isEmpty, "Cancel is not an error")
        XCTAssertFalse(flow.isBusy)
    }

    func testAVideoSeveralFilesOrAHugeImageNeverReachTheEditor() async {
        let video = AttachmentInput(data: Data([1]), name: "clip.mov", mimeType: "video/quicktime")
        let huge = AttachmentInput(
            data: Data([1]), name: "big.png", mimeType: "image/png", declaredBytes: 17 * 1024 * 1024)
        let animated = AttachmentInput(data: Data([1]), name: "loop.gif", mimeType: "image/gif")
        for picked in [[video], [original, original], [huge], [animated]] {
            let recorder = Recorder()
            let flow = flow(recorder, picked: picked) { $0 }
            await flow.attach(root: "/home/alice")
            XCTAssertEqual(recorder.events, ["pick-editImage"], "\(picked.map(\.name))")
            XCTAssertEqual(recorder.notices, ["Choose one still image, up to 16 MB"])
            XCTAssertTrue(recorder.plans.isEmpty)
        }
    }

    func testEditedNamesKeepTheBaseNameAndBecomePNG() {
        XCTAssertEqual(ImageEditRules.editedName(for: "IMG_0042.heic"), "IMG_0042-edited.png")
        XCTAssertEqual(ImageEditRules.editedName(for: "shot.final.JPG"), "shot.final-edited.png")
        XCTAssertEqual(ImageEditRules.editedName(for: "clipboard"), "clipboard-edited.png")
        XCTAssertEqual(ImageEditRules.editedName(for: ""), "image-edited.png")
    }
}
