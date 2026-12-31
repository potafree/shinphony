import Foundation
import ShinFiles
import XCTest
@testable import TerminalScreen

/// NR-52b: the terminal attachment flow around NR-52a's upload pipeline —
/// the Pro gate before any picker, the quality choice, the capsule and the
/// Windows Ctrl+V route.
@MainActor
final class AttachmentFlowTests: XCTestCase {
    final class Recorder {
        var events: [String] = []
        var plans: [AttachmentUploadPlan] = []
        var qualityOffers: [AttachmentQualityOffer] = []
        var inserted: [String] = []
        var notices: [String] = []
        var capsules: [AttachmentCapsuleState] = []
        var picks: [AttachmentPickerSource] = []
        var remoteControlV = 0
        var hideCount = 0
    }

    private func makeStore() -> AttachmentQualityStore {
        let name = "nr52b-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.removePersistentDomain(forName: name)
        return AttachmentQualityStore(defaults: defaults)
    }

    private func input(_ name: String, mime: String? = nil, bytes: Int = 1024) -> AttachmentInput {
        AttachmentInput(data: Data(repeating: 1, count: bytes), name: name, mimeType: mime)
    }

    private func makeDependencies(
        _ recorder: Recorder,
        allowed: Bool = true,
        hasClipboardImage: Bool = false,
        sources: [AttachmentPickerSource] = [.photos],
        pick: @escaping @MainActor (AttachmentPickerSource) async -> [AttachmentInput] = { _ in
            [AttachmentInput(data: Data([1]), name: "IMG_1.heic", mimeType: "image/heic")]
        },
        qualityChoice: AttachmentQuality? = nil,
        upload: @escaping @MainActor (AttachmentUploadPlan, AttachmentUploadBatch) async -> AttachmentUploadResult = { _, _ in
            .inserted(references: "`/tmp/a.png`", remotePaths: ["/tmp/a.png"])
        },
        compressionAvailable: Bool = true,
        store: AttachmentQualityStore
    ) -> TerminalAttachmentFlow.Dependencies {
        var sourceIndex = 0
        return TerminalAttachmentFlow.Dependencies(
            requestAccess: {
                recorder.events.append("access")
                return allowed
            },
            presentPicker: { hasImage in
                recorder.events.append("menu")
                recorder.events.append(hasImage ? "menu-image" : "menu-no-image")
                let source = sources[min(sourceIndex, sources.count - 1)]
                sourceIndex += 1
                return source
            },
            pick: { source in
                recorder.events.append("pick")
                recorder.picks.append(source)
                return await pick(source)
            },
            hasClipboardImage: { hasClipboardImage },
            presentQuality: { offer in
                recorder.events.append("quality")
                recorder.qualityOffers.append(offer)
                return qualityChoice
            },
            runUpload: { plan, batch in
                recorder.events.append("upload")
                recorder.plans.append(plan)
                return await upload(plan, batch)
            },
            insert: { reference in
                recorder.events.append("insert")
                recorder.inserted.append(reference)
            },
            sendRemoteControlV: {
                recorder.events.append("control-v")
                recorder.remoteControlV += 1
            },
            showCapsule: { state in
                recorder.events.append("capsule-\(state.stage.rawValue)")
                recorder.capsules.append(state)
            },
            hideCapsule: {
                recorder.events.append("hide")
                recorder.hideCount += 1
            },
            notice: { recorder.notices.append($0) },
            hold: { _ in },
            compressionAvailable: compressionAvailable,
            qualityStore: store,
            trace: { recorder.events.append("trace:\($0)") }
        )
    }

    private func flow(_ recorder: Recorder, _ dependencies: TerminalAttachmentFlow.Dependencies) -> TerminalAttachmentFlow {
        TerminalAttachmentFlow(dependencies: dependencies)
    }

    func testTheProGateRunsBeforeThePickerAndTheCredential() async {
        let recorder = Recorder()
        let dependencies = makeDependencies(recorder, store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice", hostName: "Mac mini")
        XCTAssertEqual(recorder.events.prefix(4).map { $0 }, ["access", "menu", "menu-no-image", "pick"])
        XCTAssertEqual(recorder.events.last, "hide")
        XCTAssertTrue(recorder.events.contains("upload"))
    }

    func testADeniedProGateNeverOpensThePicker() async {
        let recorder = Recorder()
        let dependencies = makeDependencies(recorder, allowed: false, store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertEqual(recorder.events, ["access"])
        XCTAssertTrue(recorder.picks.isEmpty)
        XCTAssertTrue(recorder.plans.isEmpty)
        XCTAssertTrue(recorder.capsules.isEmpty)
    }

    func testPhotosAndClipboardAllowSmallerWhileChosenFilesDoNot() async {
        for (source, expected) in [(AttachmentPickerSource.photos, true), (.clipboardImage, true), (.files, false)] {
            let recorder = Recorder()
            let dependencies = makeDependencies(recorder, sources: [source], store: makeStore())
            await flow(recorder, dependencies).attach(root: "/home/alice")
            XCTAssertEqual(recorder.plans.first?.source, source)
            XCTAssertEqual(recorder.plans.first?.smallerAllowed, expected, "\(source)")
        }
    }

    func testTheQualityChoiceIsOfferedOnlyWhenSomethingCanBeMadeSmaller() async {
        // A chosen file is uploaded exactly as picked: no size choice.
        var recorder = Recorder()
        var dependencies = makeDependencies(recorder, sources: [.files], store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertFalse(recorder.events.contains("quality"))

        // A photo can be re-encoded.
        recorder = Recorder()
        dependencies = makeDependencies(recorder, sources: [.photos], store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertTrue(recorder.events.contains("quality"))

        // A text file picked from the photo library cannot.
        recorder = Recorder()
        dependencies = makeDependencies(
            recorder, sources: [.photos], pick: { _ in [self.input("notes.txt", mime: "text/plain")] },
            store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertFalse(recorder.events.contains("quality"))

        // Compression is an iOS capability.
        recorder = Recorder()
        dependencies = makeDependencies(recorder, sources: [.photos], compressionAvailable: false, store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertFalse(recorder.events.contains("quality"))
    }

    func testQualityDefaultsToSmallerAndRemembersOriginal() async {
        let store = makeStore()
        XCTAssertEqual(store.load(), .smaller)

        var recorder = Recorder()
        var dependencies = makeDependencies(recorder, qualityChoice: .original, store: store)
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertEqual(recorder.qualityOffers.first?.stored, .smaller, "the offer starts from the remembered default")
        XCTAssertEqual(recorder.plans.first?.quality, .original)
        XCTAssertEqual(store.load(), .original)

        recorder = Recorder()
        dependencies = makeDependencies(recorder, qualityChoice: nil, store: store)
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertEqual(recorder.qualityOffers.first?.stored, .original, "a later upload loads the remembered value")
        XCTAssertEqual(recorder.plans.first?.quality, .original, "dismissing the sheet keeps it")
    }

    func testTheQualityOfferQuotesALargeVideoSizeAndTheLargeVideoThreshold() async {
        let video = AttachmentInput(
            data: Data(repeating: 3, count: 20 << 20), name: "recording.mp4", mimeType: "video/mp4")
        let recorder = Recorder()
        let dependencies = makeDependencies(recorder, pick: { _ in [video] }, store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertEqual(recorder.qualityOffers.first?.videoSizeLine, "20 MB → about 7 MB")
        XCTAssertEqual(recorder.qualityOffers.first?.fileCount, 1)
        XCTAssertNil(recorder.plans.first?.largeVideoBytes)

        let huge = AttachmentInput(
            data: Data(), name: "huge.mp4", mimeType: "video/mp4", declaredBytes: 600 << 20)
        let other = Recorder()
        let hugeDependencies = makeDependencies(other, pick: { _ in [huge] }, store: makeStore())
        await flow(other, hugeDependencies).attach(root: "/home/alice")
        XCTAssertEqual(other.plans.first?.largeVideoBytes, 600 << 20)
    }

    func testSuccessClosesTheRingIntoACheckAndInsertsWithoutEnter() async {
        let reference = "Please inspect this image: `/tmp/shinphony-1-1-a.png`"
        let recorder = Recorder()
        let dependencies = makeDependencies(recorder, upload: { _, _ in
            .inserted(references: reference, remotePaths: ["/tmp/shinphony-1-1-a.png"])
        }, store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")

        XCTAssertEqual(recorder.inserted, [reference])
        XCTAssertFalse(reference.contains("\n") || reference.contains("\r"))
        XCTAssertEqual(recorder.capsules.last?.stage, .done)
        XCTAssertEqual(recorder.capsules.last?.progress, 1)
        XCTAssertFalse(recorder.capsules.contains { $0.stage == .failed })
        XCTAssertTrue(recorder.notices.isEmpty)
        XCTAssertEqual(recorder.events.last, "hide")
    }

    func testCancelStopsTheBatchAndSaysSoWithoutABanner() async {
        let recorder = Recorder()
        var batch: AttachmentUploadBatch?
        let dependencies = makeDependencies(recorder, upload: { _, running in
            batch = running
            return await withCheckedContinuation { continuation in
                running.onCancel { continuation.resume(returning: .cancelled(leftoverDetail: nil)) }
            }
        }, store: makeStore())
        let flow = flow(recorder, dependencies)
        let task = Task { await flow.attach(root: "/home/alice") }
        while recorder.plans.isEmpty { await Task.yield() }
        // The flow is the cancel seam the capsule's × calls.
        XCTAssertEqual(batch?.cancelReason, nil)
        flow.cancel()
        await task.value

        XCTAssertEqual(recorder.capsules.last?.stage, .cancelled)
        XCTAssertEqual(recorder.capsules.last?.primary, "Upload cancelled")
        XCTAssertTrue(recorder.notices.isEmpty)
        XCTAssertEqual(recorder.events.last, "hide")
    }

    func testLeavingTheWorkspaceCancelsQuietly() async {
        let recorder = Recorder()
        var batch: AttachmentUploadBatch?
        let dependencies = makeDependencies(recorder, upload: { _, running in
            batch = running
            return await withCheckedContinuation { continuation in
                running.onCancel { continuation.resume(returning: .cancelled(leftoverDetail: nil)) }
            }
        }, store: makeStore())
        let flow = flow(recorder, dependencies)
        let task = Task { await flow.attach(root: "/home/alice") }
        while flow.activeBatch == nil { await Task.yield() }
        flow.leaveWorkspace()
        await task.value

        XCTAssertEqual(batch?.cancelReason, .disposed)
        XCTAssertFalse(recorder.capsules.contains { $0.stage == .cancelled }, "a quiet leave shows no result capsule")
        XCTAssertTrue(recorder.notices.isEmpty)
        XCTAssertEqual(recorder.hideCount, 1)
    }

    func testAPartialFailureKeepsTheInsertedReferenceAndNamesTheFailedFileOnce() async {
        let recorder = Recorder()
        let dependencies = makeDependencies(recorder, upload: { _, _ in
            .partial(
                completedRemotePaths: ["/tmp/one.png"],
                references: "Please inspect this image: `/tmp/one.png`",
                failedName: "two.png",
                detail: "two.png could not be uploaded: connection lost")
        }, store: makeStore())
        await flow(recorder, dependencies).attach(root: "/home/alice")
        XCTAssertEqual(recorder.inserted.count, 1)
        XCTAssertEqual(recorder.capsules.last?.stage, .failed)
        XCTAssertEqual(recorder.capsules.last?.detail, "two.png could not be uploaded: connection lost")
        XCTAssertEqual(recorder.notices.count, 0)
    }

    func testAWindowsControlVUploadsAClipboardImageOrSendsTheRemoteControlV() async {
        // Windows target with an image: the Pro gate runs, the picker menu is
        // skipped, and the clipboard image is uploaded.
        var recorder = Recorder()
        var dependencies = makeDependencies(recorder, hasClipboardImage: true, sources: [.clipboardImage], store: makeStore())
        var handled = await flow(recorder, dependencies).pasteControlV(isWindowsTarget: true, root: "/home/alice")
        XCTAssertTrue(handled)
        XCTAssertEqual(recorder.events.prefix(2).map { $0 }, ["access", "pick"])
        XCTAssertEqual(recorder.picks, [.clipboardImage])
        XCTAssertTrue(recorder.events.contains("upload"))
        XCTAssertEqual(recorder.remoteControlV, 0)

        // No image: the remote still gets its Ctrl+V byte.
        recorder = Recorder()
        dependencies = makeDependencies(recorder, hasClipboardImage: false, store: makeStore())
        handled = await flow(recorder, dependencies).pasteControlV(isWindowsTarget: true, root: "/home/alice")
        XCTAssertTrue(handled)
        XCTAssertEqual(recorder.events, ["control-v"])
        XCTAssertEqual(recorder.remoteControlV, 1)

        // Not a Windows target: the key travels normally.
        recorder = Recorder()
        dependencies = makeDependencies(recorder, hasClipboardImage: true, store: makeStore())
        handled = await flow(recorder, dependencies).pasteControlV(isWindowsTarget: false, root: "/home/alice")
        XCTAssertFalse(handled)
        XCTAssertTrue(recorder.events.isEmpty)
    }

    func testThePickerMenuOffersTheClipboardOnlyWhenItHoldsAnImage() {
        let without = AttachmentPickerMenu.items(hasClipboardImage: false)
        XCTAssertEqual(without.map(\.source), [.photos, .editImage, .files])
        XCTAssertTrue(without.allSatisfy(\.isEnabled))

        let with = AttachmentPickerMenu.items(hasClipboardImage: true)
        XCTAssertEqual(with.map(\.source), [.clipboardImage, .photos, .editImage, .files])
        XCTAssertTrue(with.first?.title.contains("clipboard") ?? false)
    }

    func testTheCapsuleReadsTheBatchLinesAndProgress() {
        let batch = AttachmentUploadBatch(
            count: 3, preparingLabel: "Preparing 3 files", preparingDetail: nil,
            names: ["a.png", "b.png", "c.png"])
        var state = AttachmentCapsuleState.forBatch(batch)
        XCTAssertEqual(state.stage, .preparing)
        XCTAssertEqual(state.primary, "Preparing 3 files")
        XCTAssertNil(state.progress)

        batch.phase = .uploading
        batch.index = 2
        batch.totalBytes = 12 << 20
        batch.sentBytes = 5 << 20
        state = .forBatch(batch)
        XCTAssertEqual(state.stage, .uploading)
        XCTAssertEqual(state.primary, "Uploading 2 of 3")
        XCTAssertEqual(state.detail, "5 of 12 MB")
        XCTAssertEqual(state.progress ?? 0, 5.0 / 12.0, accuracy: 0.001)
        XCTAssertFalse(state.detailIsName)
    }

    func testTheCapsuleResultStages() {
        let inserted = AttachmentCapsuleState.result(
            for: .inserted(references: "`/tmp/a.png`", remotePaths: ["/tmp/a.png"]),
            files: [input("a.png", mime: "image/png")])
        XCTAssertEqual(inserted.stage, .done)
        XCTAssertEqual(inserted.primary, "Uploaded")
        XCTAssertEqual(inserted.detail, "a.png")
        XCTAssertEqual(inserted.progress, 1)

        let cancelled = AttachmentCapsuleState.result(for: .cancelled(leftoverDetail: nil))
        XCTAssertEqual(cancelled.stage, .cancelled)
        XCTAssertEqual(cancelled.primary, "Upload cancelled")
        XCTAssertNil(cancelled.detail)

        let leftover = AttachmentCapsuleState.result(for: .cancelled(leftoverDetail: "Could not remove from Mac mini: a.png"))
        XCTAssertEqual(leftover.stage, .cancelled)
        XCTAssertEqual(leftover.detail, "Could not remove from Mac mini: a.png")

        let failed = AttachmentCapsuleState.result(for: .failed(detail: "disk full"))
        XCTAssertEqual(failed.stage, .failed)
        XCTAssertEqual(failed.primary, "Upload failed")
        XCTAssertEqual(failed.detail, "disk full")
    }

    func testTheControlVPolicyKeepsTheRemoteKeyOutsideWindows() {
        XCTAssertEqual(
            AttachmentControlVPolicy.route(isWindowsTarget: true, hasClipboardImage: true),
            .uploadClipboardImage)
        XCTAssertEqual(
            AttachmentControlVPolicy.route(isWindowsTarget: true, hasClipboardImage: false),
            .remoteControlV)
        XCTAssertEqual(
            AttachmentControlVPolicy.route(isWindowsTarget: false, hasClipboardImage: true),
            .passThrough)
    }

    func testThePlanBuildsAPipelineWithItsOwnQualityAndSmallerRule() async {
        let store = makeStore()
        let recorder = Recorder()
        let dependencies = makeDependencies(recorder, sources: [.files], qualityChoice: nil, store: store)
        await flow(recorder, dependencies).attach(root: "/home/alice")
        guard let plan = recorder.plans.first else { return XCTFail("no plan") }
        XCTAssertEqual(plan.quality, .original)
        XCTAssertFalse(plan.smallerAllowed)
        XCTAssertEqual(plan.root, "/home/alice")
        XCTAssertEqual(plan.preparingLines.primary, "Preparing")
        XCTAssertEqual(plan.preparingLines.detail, "IMG_1.heic")
    }
}
