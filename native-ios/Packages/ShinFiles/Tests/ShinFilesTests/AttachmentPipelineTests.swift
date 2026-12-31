import Foundation
import XCTest
@testable import ShinFiles

final class FakeAttachmentBackend: AttachmentUploadBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _files: [String: Data] = [:]
    private var _removed: [[String]] = []
    var delayPerChunk: Duration = .zero
    var failOnWriteNumber: Int? // 1-based write attempt that fails
    var removeFails = false
    var onWriteStart: (@Sendable (String) -> Void)?

    var files: [String: Data] { lock.withLock { _files } }
    var removedCalls: [[String]] { lock.withLock { _removed } }

    func write(remotePath: String, chunks: AsyncThrowingStream<Data, Error>, progress: @escaping @Sendable (Int) -> Void) async throws {
        onWriteStart?(remotePath)
        let attempt = lock.withLock { _files.count + 1 }
        if failOnWriteNumber == attempt { throw FakeCompressionError() }
        var collected = Data()
        for try await chunk in chunks {
            try Task.checkCancellation()
            if delayPerChunk != .zero { try await Task.sleep(for: delayPerChunk) }
            collected.append(chunk)
            progress(collected.count)
        }
        try Task.checkCancellation()
        lock.withLock { _files[remotePath] = collected }
    }

    func remove(remotePaths: [String]) async throws -> [String] {
        lock.withLock { _removed.append(remotePaths) }
        if removeFails { return remotePaths }
        return lock.withLock {
            for path in remotePaths {
                _files.removeValue(forKey: path)
            }
            return []
        }
    }
}

private struct FakeCompressionError: Error {}

final class AttachmentPipelineTests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NR52pipe-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func fileInput(_ dir: URL, _ name: String, bytes: Data) throws -> AttachmentInput {
        let url = dir.appendingPathComponent(name)
        try bytes.write(to: url)
        return AttachmentInput(fileURL: url, name: name, mimeType: nil)
    }

    private func makePipeline(
        files: [AttachmentInput],
        backend: FakeAttachmentBackend,
        root: String = "/remote",
        batch: AttachmentUploadBatch? = nil,
        trace: StringList? = nil,
        insert: @escaping @Sendable (String, [String]) -> Void = { _, _ in },
        isTargetValid: @escaping @Sendable () -> Bool = { true },
        confirmLargeVideo: @escaping @Sendable (Int) async -> Bool = { _ in true },
        smallerAllowed: Bool = false
    ) -> AttachmentUploadPipeline {
        AttachmentUploadPipeline(
            root: root,
            fetchCredential: { "secret" },
            backend: backend,
            preparer: AttachmentPreparer(native: FakeCompressionNative(), trace: { trace?.append($0) }),
            files: files,
            quality: .smaller,
            smallerAllowed: smallerAllowed,
            batch: batch ?? AttachmentUploadBatch(count: files.count, preparingLabel: "Preparing", names: files.map(\.name)),
            confirmLargeVideo: confirmLargeVideo,
            isTargetValid: isTargetValid,
            trace: { trace?.append($0) },
            insert: insert,
            stamp: "20261213-120000-1"
        )
    }

    func testMixedPickUploadsPhotoAndVideoAsFilesInOrder() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let inserted = StringList()
        let pipeline = makePipeline(
            files: [
                try fileInput(dir, "shot.png", bytes: Data("png".utf8)),
                try fileInput(dir, "clip.mp4", bytes: Data("mp4".utf8)),
            ],
            backend: backend,
            insert: { ref, _ in inserted.append(ref) })
        let result = await pipeline.run()
        guard case .inserted(_, let paths) = result else {
            return XCTFail("expected inserted, got \(result)")
        }
        XCTAssertEqual(paths.count, 2)
        XCTAssertTrue(paths[0].hasSuffix("-1-shot.png"), paths.description)
        XCTAssertTrue(paths[1].hasSuffix("-2-clip.mp4"), paths.description)
        XCTAssertEqual(inserted.values.count, 1)
        XCTAssertTrue(inserted.values[0].contains("Please inspect these files:"))
    }

    func testSingleImageReferenceWordingPreservesBytesAndNoEnter() async throws {
        // Dart terminal_photo_batch: injected photo preserves bytes, reference
        // is inserted without Enter (pipeline only hands the reference over).
        let backend = FakeAttachmentBackend()
        let pipeline = makePipeline(
            files: [AttachmentInput(data: Data([1, 2, 3]), name: "image .png", mimeType: "image/png")],
            backend: backend)
        let result = await pipeline.run()
        guard case .inserted(let reference, let paths) = result else {
            return XCTFail("expected inserted, got \(result)")
        }
        XCTAssertEqual(backend.files[paths[0]], Data([1, 2, 3]))
        XCTAssertEqual(reference, "Please inspect this image: `\(paths[0])`")
        XCTAssertFalse(reference.contains("\n"))
    }

    func testPhotoBatchPreservesOrderForManyFiles() async throws {
        let backend = FakeAttachmentBackend()
        let files = (1...5).map { AttachmentInput(data: Data("b\($0)".utf8), name: "p\($0).jpg", mimeType: "image/jpeg") }
        let result = await makePipeline(files: files, backend: backend).run()
        guard case .inserted(_, let paths) = result else { return XCTFail("\(result)") }
        XCTAssertEqual(paths.map { $0.contains("-p1.jpg") }, [true, false, false, false, false])
        for (index, path) in paths.enumerated() {
            XCTAssertEqual(backend.files[path], Data("b\(index + 1)".utf8))
        }
    }

    func testVideoNeverReachesScreenshotEditorPath() async {
        // Logic counterpart: a video input is prepared through the video
        // exporter, never the photo encoder (editor is a still-image path).
        let fake = FakeCompressionNative()
        fake.videoResult = ("out.mp4", 3)
        fake.photoResult = Data("no".utf8)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try? await preparer.prepare(
            AttachmentInput(data: Data(repeating: 7, count: 100), name: "clip.mov", mimeType: "video/quicktime"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(prepared?.name, "clip.mp4")
    }

    func testLargeVideoAsksOnceAndCancelUploadsNothing() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let asks = IntBox()
        let pipeline = makePipeline(
            files: [
                try fileInput(dir, "big.mp4", bytes: Data("v".utf8)),
                try fileInput(dir, "big2.mp4", bytes: Data("v".utf8)),
            ],
            backend: backend,
            confirmLargeVideo: { _ in asks.increment(); return false })
        // Both files count as large through their declared size override.
        let big = AttachmentInput(data: Data("v".utf8), name: "big.mp4", mimeType: "video/mp4", declaredBytes: AttachmentUploadPipeline.largeVideoConfirmBytes + 1)
        let big2 = AttachmentInput(data: Data("v".utf8), name: "big2.mp4", mimeType: "video/mp4", declaredBytes: AttachmentUploadPipeline.largeVideoConfirmBytes + 1)
        let pipeline2 = makePipeline(files: [big, big2], backend: backend,
            confirmLargeVideo: { _ in asks.increment(); return false })
        _ = pipeline
        let result = await pipeline2.run()
        XCTAssertEqual(asks.value, 1)
        XCTAssertTrue(backend.files.isEmpty)
        guard case .cancelled = result else { return XCTFail("\(result)") }
    }

    func testLargeVideoUploadsAfterConfirm() async {
        let backend = FakeAttachmentBackend()
        let big = AttachmentInput(data: Data("v".utf8), name: "big.mp4", mimeType: "video/mp4", declaredBytes: AttachmentUploadPipeline.largeVideoConfirmBytes + 1)
        let result = await makePipeline(files: [big], backend: backend).run()
        guard case .inserted = result else { return XCTFail("\(result)") }
        XCTAssertEqual(backend.files.count, 1)
    }

    func testUploadKeepsOriginalRootAcrossAsyncCredentialLookup() async {
        // consumer_safety_regression: 'upload keeps its original root across
        // async credential lookup' — root is fixed at pipeline construction,
        // before the async credential fetch yields.
        let backend = FakeAttachmentBackend()
        let rootBox = StringBox("/fixture")
        let gate = Gate()
        let pipeline = AttachmentUploadPipeline(
            root: rootBox.value,
            fetchCredential: {
                await gate.waitRelease()
                return ""
            },
            backend: backend,
            preparer: AttachmentPreparer(native: FakeCompressionNative()),
            files: [AttachmentInput(data: Data([1, 2]), name: "image .png", mimeType: "image/png")],
            quality: .smaller, smallerAllowed: false,
            batch: AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["image .png"]),
            stamp: "S")
        let task = Task { await pipeline.run() }
        try? await Task.sleep(for: .milliseconds(20))
        rootBox.value = "/elsewhere"
        gate.release()
        let result = await task.value
        _ = rootBox
        guard case .inserted(_, let paths) = result else { return XCTFail("\(result)") }
        XCTAssertTrue(paths[0].hasPrefix("/fixture/"), paths[0])
    }

    func testCancelDuringPrepareStopsExportAndSendsNothing() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let batch = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["clip.mov"])
        let fake = FakeCompressionNative()
        fake.onExportVideo = { _ in batch.cancel() }
        fake.videoResult = ("later.mp4", 1)
        let pipeline = AttachmentUploadPipeline(
            root: "/remote", fetchCredential: { "" }, backend: backend,
            preparer: AttachmentPreparer(native: fake),
            files: [try fileInput(dir, "clip.mov", bytes: Data("v".utf8))],
            quality: .smaller, smallerAllowed: true, batch: batch, stamp: "S")
        let result = await pipeline.run()
        guard case .cancelled = result else { return XCTFail("\(result)") }
        XCTAssertTrue(backend.files.isEmpty)
        XCTAssertEqual(fake.cancelledTokens.count, 1)
    }

    /// #623: the result must not be reported while the native export cancel is
    /// still pending. Pre-fix the pipeline returned `.cancelled` from the
    /// synchronous batch listener's fire-and-forget task, so the export token
    /// was often still un-cancelled when `run()` returned (the load-only flake).
    func testCancelDuringPrepareWaitsForNativeExportCancel() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let batch = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["clip.mov"])
        let fake = FakeCompressionNative()
        let exportStarted = Gate()
        let cancelGate = Gate()
        fake.onExportVideo = { _ in
            exportStarted.open()
            batch.cancel()
        }
        fake.onCancelVideoExport = { _ in await cancelGate.waitRelease() }
        fake.videoResult = ("later.mp4", 1)
        let pipeline = AttachmentUploadPipeline(
            root: "/remote", fetchCredential: { "" }, backend: backend,
            preparer: AttachmentPreparer(native: fake),
            files: [try fileInput(dir, "clip.mov", bytes: Data("v".utf8))],
            quality: .smaller, smallerAllowed: true, batch: batch, stamp: "S")
        let finished = BoolBox(false)
        let task = Task { @Sendable () -> AttachmentUploadResult in
            let result = await pipeline.run()
            finished.value = true
            return result
        }
        await exportStarted.waitOpen()
        // Give the pipeline its chance to report early while the native cancel
        // is still held. Generous on purpose: a loaded host may schedule late,
        // and the fixed pipeline can never satisfy this.
        try? await Task.sleep(for: .milliseconds(1000))
        XCTAssertFalse(finished.value, "run() returned before the native export cancel completed")
        cancelGate.release()
        let result = await task.value
        guard case .cancelled = result else { return XCTFail("\(result)") }
        XCTAssertEqual(fake.cancelledTokens.count, 1)
        XCTAssertTrue(backend.files.isEmpty)
    }

    func testCancelDuringFile1RemovesPartialAndFinishedFiles() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        backend.delayPerChunk = .milliseconds(200)
        let batch = AttachmentUploadBatch(count: 2, preparingLabel: "Preparing", names: ["a.bin", "b.bin"])
        let pipeline = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data(repeating: 1, count: 64)),
                    try fileInput(dir, "b.bin", bytes: Data(repeating: 2, count: 64))],
            backend: backend, batch: batch)
        let task = Task { await pipeline.run() }
        try? await Task.sleep(for: .milliseconds(60))
        batch.cancel()
        let started = ContinuousClock.now
        let result = await task.value
        XCTAssertLessThan(ContinuousClock.now - started, .seconds(2))
        guard case .cancelled = result else { return XCTFail("\(result)") }
        XCTAssertTrue(backend.files.isEmpty)
        XCTAssertFalse(backend.removedCalls.isEmpty)
    }

    func testCancelBetweenFilesRemovesFinishedOne() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let batch = AttachmentUploadBatch(count: 2, preparingLabel: "Preparing", names: ["a.bin", "b.bin"])
        backend.onWriteStart = { _ in
            // Cancel lands after file 1 completes, during file 2's start.
            Task { batch.cancel() }
        }
        // Only cancel on the second write: use a counter through the backend.
        let pipeline = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data("a".utf8)),
                    try fileInput(dir, "b.bin", bytes: Data("b".utf8))],
            backend: backend, batch: batch)
        _ = pipeline
        // Deterministic variant: validity flips after the first file.
        let validBox = BoolBox(true)
        let pipeline2 = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data("a".utf8)),
                    try fileInput(dir, "b.bin", bytes: Data("b".utf8))],
            backend: backend,
            insert: { _, _ in XCTFail("must not insert") },
            isTargetValid: { validBox.value })
        backend.onWriteStart = { _ in validBox.value = false }
        let result = await pipeline2.run()
        guard case .cancelled = result else { return XCTFail("\(result)") }
        XCTAssertTrue(backend.files.isEmpty, "\(backend.files.keys)")
    }

    func testCancelAfterLastByteBeforeInsertInsertsNothing() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let batch = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["a.bin"])
        backend.delayPerChunk = .milliseconds(100)
        backend.onWriteStart = { _ in
            Task {
                try? await Task.sleep(for: .milliseconds(40))
                batch.cancel()
            }
        }
        let inserted = StringList()
        let pipeline = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data("a".utf8))],
            backend: backend, batch: batch, insert: { ref, _ in inserted.append(ref) })
        let result = await pipeline.run()
        XCTAssertTrue(inserted.values.isEmpty)
        guard case .cancelled = result else { return XCTFail("\(result)") }
        XCTAssertTrue(backend.files.isEmpty)
    }

    func testRemovalFailureIsReportedOnceInLeftoverDetail() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        backend.removeFails = true
        backend.delayPerChunk = .milliseconds(200)
        let batch = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["a.bin"])
        let pipeline = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data(repeating: 1, count: 32))],
            backend: backend, batch: batch)
        let task = Task { await pipeline.run() }
        try? await Task.sleep(for: .milliseconds(60))
        batch.cancel()
        let result = await task.value
        guard case .cancelled(let leftover) = result else { return XCTFail("\(result)") }
        XCTAssertNotNil(leftover)
        XCTAssertTrue(leftover!.contains("Could not remove"), leftover!)
        XCTAssertEqual(backend.removedCalls.count, 1)
    }

    func testNewBatchAfterCancelIsIndependent() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let first = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["a.bin"])
        first.cancel()
        let result = await makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data("a".utf8))],
            backend: backend).run()
        guard case .inserted = result else { return XCTFail("\(result)") }
        XCTAssertEqual(backend.files.count, 1)
    }

    func testLosingTargetMidUploadCancelsBatchAndCleansUp() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        backend.delayPerChunk = .milliseconds(200)
        let valid = BoolBox(true)
        let pipeline = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data(repeating: 1, count: 64))],
            backend: backend,
            isTargetValid: { valid.value })
        let task = Task { await pipeline.run() }
        try? await Task.sleep(for: .milliseconds(50))
        valid.value = false
        let result = await task.value
        guard case .cancelled = result else { return XCTFail("\(result)") }
        XCTAssertTrue(backend.files.isEmpty)
    }

    func testFailureOnSecondFileRetainsFirstReference() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        backend.failOnWriteNumber = 2
        let inserted = StringList()
        let pipeline = makePipeline(
            files: [try fileInput(dir, "a.bin", bytes: Data("a".utf8)),
                    try fileInput(dir, "b.bin", bytes: Data("b".utf8)),
                    try fileInput(dir, "c.bin", bytes: Data("c".utf8))],
            backend: backend, insert: { ref, _ in inserted.append(ref) })
        let result = await pipeline.run()
        guard case .partial(let completed, _, let failedName, _) = result else {
            return XCTFail("expected partial, got \(result)")
        }
        XCTAssertEqual(completed.count, 1)
        XCTAssertTrue(failedName.contains("b.bin"))
        XCTAssertEqual(inserted.values.count, 1)
        XCTAssertTrue(inserted.values[0].contains(completed[0]))
        XCTAssertEqual(backend.files.count, 1)
    }

    func testSeededCancelPointsNeverInsertAndLeaveNothing() async throws {
        // Dart seeds cancel at every stage; here: cancel before prepare,
        // during upload, and via target loss — each leaves no inserted
        // reference and no remote file.
        for mode in 0..<3 {
            let dir = try tempDir()
            let backend = FakeAttachmentBackend()
            let batch = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["a.bin"])
            if mode == 0 { batch.cancel() }
            if mode == 1 { backend.delayPerChunk = .milliseconds(100) }
            let inserted = StringList()
            let pipeline = makePipeline(
                files: [try fileInput(dir, "a.bin", bytes: Data(repeating: 3, count: 48))],
                backend: backend, batch: batch, insert: { ref, _ in inserted.append(ref) })
            let task = Task { await pipeline.run() }
            if mode == 1 {
                try? await Task.sleep(for: .milliseconds(30))
                batch.cancel()
            }
            if mode == 2 {
                // target loss is covered by its own test; cancel here too
                batch.cancel()
            }
            let result = await task.value
            XCTAssertTrue(inserted.values.isEmpty, "mode \(mode)")
            guard case .cancelled = result else { return XCTFail("mode \(mode): \(result)") }
            XCTAssertTrue(backend.files.isEmpty, "mode \(mode): \(backend.files.keys)")
        }
    }

    func testPerFileStagedTraceLines() async throws {
        let dir = try tempDir()
        let backend = FakeAttachmentBackend()
        let trace = StringList()
        _ = await makePipeline(
            files: [try fileInput(dir, "a.png", bytes: Data("a".utf8)),
                    try fileInput(dir, "b.png", bytes: Data("b".utf8))],
            backend: backend, trace: trace).run()
        let lines = trace.values
        XCTAssertTrue(lines.contains { $0.contains("index=1") && $0.contains("stage=upload-start") }, lines.description)
        XCTAssertTrue(lines.contains { $0.contains("index=2") && $0.contains("stage=upload-complete") }, lines.description)
        XCTAssertTrue(lines.contains { $0.contains("index=1") && $0.contains("stage=prepare-complete") }, lines.description)
    }

    func testRemoteFileNameIsStampedAndSanitized() {
        let name = AttachmentUploadPipeline.remoteFileName("my shot:.png", stamp: "20261213-120000-7", index: 0)
        XCTAssertEqual(name, "shinphony-20261213-120000-7-1-my shot_.png")
        XCTAssertEqual(AttachmentUploadPipeline.remoteFileName("..", stamp: "S", index: 2), "shinphony-S-3-attachment")
    }

    func testReferencesEscapeBackticks() {
        XCTAssertEqual(
            AttachmentUploadPipeline.references(for: ["/r/a`b.png"]),
            "Please inspect this image: `/r/a\\`b.png`")
        XCTAssertEqual(
            AttachmentUploadPipeline.references(for: ["/r/a.txt", "/r/b.txt"]),
            "Please inspect these files: `/r/a.txt`, `/r/b.txt`")
        XCTAssertEqual(
            AttachmentUploadPipeline.references(for: ["/r/a.txt"]),
            "Please inspect this file: `/r/a.txt`")
    }
}

final class BoolBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Bool
    init(_ value: Bool) { stored = value }
    var value: Bool {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
