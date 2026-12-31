import Foundation
import XCTest
@testable import ShinFiles

final class AttachmentUploadBatchTests: XCTestCase {
    private func makeBatch(count: Int = 1, names: [String] = []) -> AttachmentUploadBatch {
        AttachmentUploadBatch(count: count, preparingLabel: "Preparing", names: names)
    }

    func testGuardCancelFailsStepAtOnceAndLateResultIsIgnored() async {
        let batch = makeBatch()
        let gate = Gate()
        let task = Task { try await batch.guard { await gate.waitRelease(); return 7 } }
        try? await Task.sleep(for: .milliseconds(20))
        batch.cancel()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is AttachmentUploadCancelled {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
        gate.release()
        XCTAssertTrue(batch.isCancelled)
    }

    func testGuardResultBeforeCancelIsReturned() async throws {
        let batch = makeBatch()
        let value = try await batch.guard { 42 }
        XCTAssertEqual(value, 42)
        XCTAssertFalse(batch.isCancelled)
    }

    func testGuardStreamEndsTransferWithCancelError() async throws {
        let batch = makeBatch()
        let stream = AsyncThrowingStream<Int, Error> { cont in
            let task = Task {
                cont.yield(1)
                try? await Task.sleep(for: .milliseconds(80))
                cont.yield(2)
                cont.finish()
            }
            cont.onTermination = { _ in task.cancel() }
        }
        var seen: [Int] = []
        do {
            for try await item in batch.guardStream(stream) {
                seen.append(item)
                if item == 1 { batch.cancel() }
            }
            XCTFail("expected cancellation")
        } catch is AttachmentUploadCancelled {}
        XCTAssertEqual(seen, [1])
    }

    func testTwoBatchesNeverShareACancel() async throws {
        let first = makeBatch()
        let second = makeBatch()
        first.cancel()
        XCTAssertTrue(first.isCancelled)
        XCTAssertFalse(second.isCancelled)
        let secondValue = try await second.guard { 1 }
        XCTAssertEqual(secondValue, 1)
        XCTAssertNotEqual(first.id, second.id)
    }

    func testCancelReturnsTrueOnlyOnceAndFiresListenersOnce() {
        let batch = makeBatch()
        let box = IntBox()
        _ = batch.onCancel { box.increment() }
        XCTAssertTrue(batch.cancel())
        XCTAssertFalse(batch.cancel())
        XCTAssertEqual(box.value, 1)
        XCTAssertEqual(batch.cancelReason, .user)
    }

    func testOnCancelAfterCancelFiresImmediately() {
        let batch = makeBatch()
        batch.cancel(.targetChanged)
        let box = IntBox()
        _ = batch.onCancel { box.increment() }
        XCTAssertEqual(box.value, 1)
        XCTAssertEqual(batch.cancelReason, .targetChanged)
    }

    func testCapsuleLinesCountOverBytesOrBytesOverOneName() {
        let multi = attachmentUploadProgressLines(
            phase: .uploading, preparingLabel: "Preparing", preparingDetail: nil,
            count: 3, index: 2, sentBytes: 5 << 20, totalBytes: 12 << 20, name: nil)
        XCTAssertEqual(multi.primary, "Uploading 2 of 3")
        XCTAssertEqual(multi.detail, "5 of 12 MB")
        XCTAssertFalse(multi.detailIsName)

        let single = attachmentUploadProgressLines(
            phase: .uploading, preparingLabel: "Preparing", preparingDetail: nil,
            count: 1, index: 1, sentBytes: 5 << 20, totalBytes: 12 << 20, name: "clip.mp4")
        XCTAssertEqual(single.primary, "Uploading 5 of 12 MB")
        XCTAssertEqual(single.detail, "clip.mp4")
        XCTAssertTrue(single.detailIsName)
    }

    func testCapsuleLinesWhilePreparing() {
        let lines = attachmentUploadProgressLines(
            phase: .preparing, preparingLabel: "Preparing 2 files", preparingDetail: "20 MB → about 7 MB",
            count: 2, index: 0, sentBytes: 0, totalBytes: 0, name: nil)
        XCTAssertEqual(lines.primary, "Preparing 2 files")
        XCTAssertEqual(lines.detail, "20 MB → about 7 MB")
        XCTAssertFalse(lines.detailIsName)
    }

    func testProgressBytesUnits() {
        XCTAssertEqual(attachmentProgressBytes(800 * 1024, 40 << 20), "0.7 of 40 MB")
        XCTAssertEqual(attachmentProgressBytes(5 << 20, 12 << 20), "5 of 12 MB")
        XCTAssertEqual(attachmentProgressBytes(512, 2048), "0 of 2 KB")
        XCTAssertEqual(attachmentProgressBytes(2048, 2048), "2 of 2 KB")
        XCTAssertEqual(attachmentProgressBytes(0, (1 << 30) + (1 << 30)), "0 of 2 GB")
        XCTAssertEqual(attachmentProgressBytes(150 << 20, 200 << 20), "150 of 200 MB")
    }

    func testBatchFractionClampsWhileUploading() {
        let batch = makeBatch(count: 1)
        XCTAssertNil(batch.fraction)
        batch.phase = .uploading
        batch.totalBytes = 100
        batch.sentBytes = 250
        XCTAssertEqual(batch.fraction ?? -1, 1, accuracy: 0.0001)
    }

    func testLeftoverLineNamesFilesOnce() {
        let detail = attachmentCancelLeftoverDetail(
            ["/a/one.png", "/b/two.png", "/c/three.png"], host: "mini")
        XCTAssertEqual(detail, "Could not remove from mini: one.png, two.png and 1 more")
        XCTAssertEqual(
            attachmentCancelLeftoverDetail(["/a/one.png"], host: "mini"),
            "Could not remove from mini: one.png")
    }

    func testScratchDeletionNeverTouchesFileOutsideExportDirectory() throws {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NR52-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let outside = dir.appendingPathComponent("keep.txt")
        try Data("keep".utf8).write(to: outside)
        AttachmentMediaRules.deleteScratchFile(outside.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outside.path))

        let scratchDir = dir.appendingPathComponent("shinphony-compress").appendingPathComponent("exp1")
        try FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        let scratch = scratchDir.appendingPathComponent("clip.mp4")
        try Data("x".utf8).write(to: scratch)
        AttachmentMediaRules.deleteScratchFile(scratch.path)
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratchDir.path))
    }
}

final class StringList: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    var values: [String] { lock.withLock { stored } }
    func append(_ value: String) { lock.withLock { stored.append(value) } }
}

final class IntBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 0
    var value: Int { lock.withLock { stored } }
    func increment() { lock.withLock { stored += 1 } }
}
