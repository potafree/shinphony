import Foundation
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ShinFiles

final class FakeCompressionNative: AttachmentCompressionNative, @unchecked Sendable {
    var photoResult: Data?
    var photoError: Error?
    var videoResult: (path: String, bytes: Int)?
    var videoError: Error?
    var onExportVideo: (@Sendable (String) -> Void)?
    /// Runs inside `cancelVideoExport` before the token is recorded, so a
    /// test can hold the native cancel and watch what the caller does while
    /// it is still pending (#623).
    var onCancelVideoExport: (@Sendable (String) async -> Void)?
    var exportDelay: Duration = .zero
    private let lock = NSLock()
    private var _photoCalls: [(bytes: Int, maxEdge: Int, quality: Double, keepPNG: Bool)] = []
    private var _cancelledTokens: [String] = []
    var photoCalls: [(bytes: Int, maxEdge: Int, quality: Double, keepPNG: Bool)] { lock.withLock { _photoCalls } }
    var cancelledTokens: [String] { lock.withLock { _cancelledTokens } }

    func compressPhoto(_ bytes: Data, maxEdge: Int, quality: Double, keepPNG: Bool) async throws -> Data? {
        lock.withLock { _photoCalls.append((bytes.count, maxEdge, quality, keepPNG)) }
        if let photoError { throw photoError }
        return photoResult
    }

    func exportVideo(path: String, name: String, cancelToken: String?) async throws -> (path: String, bytes: Int)? {
        onExportVideo?(cancelToken ?? "")
        if exportDelay != .zero { try? await Task.sleep(for: exportDelay) }
        if let videoError { throw videoError }
        return videoResult
    }

    func cancelVideoExport(_ token: String) async {
        if let onCancelVideoExport { await onCancelVideoExport(token) }
        lock.withLock { _cancelledTokens.append(token) }
    }
}

private struct FakeCompressionError: Error {}

final class AttachmentPreparationTests: XCTestCase {
    private func tempDir() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("NR52prep-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testQualityStoreDefaultsSmallerAndRemembersOriginal() {
        let defaults = UserDefaults(suiteName: "NR52-\(UUID().uuidString)")!
        let store = AttachmentQualityStore(defaults: defaults)
        XCTAssertEqual(store.load(), .smaller)
        store.save(.original)
        XCTAssertEqual(store.load(), .original)
        defaults.set("bogus", forKey: AttachmentQualityStore.preferenceKey)
        XCTAssertEqual(store.load(), .smaller)
    }

    func testPNGToldApartFromCameraPhotoAndVideoToldApart() {
        XCTAssertTrue(AttachmentMediaRules.isPNG(name: "shot.png", mimeType: nil))
        XCTAssertTrue(AttachmentMediaRules.isPNG(name: "shot", mimeType: "image/png"))
        XCTAssertFalse(AttachmentMediaRules.isPNG(name: "IMG.jpg", mimeType: "image/jpeg"))
        XCTAssertTrue(AttachmentMediaRules.isVideo(name: "clip", mimeType: "video/mp4"))
        XCTAssertTrue(AttachmentMediaRules.isVideo(name: "clip.MOV", mimeType: nil))
        XCTAssertFalse(AttachmentMediaRules.isVideo(name: "photo.jpg", mimeType: "image/jpeg"))
    }

    func testVideoSizeLineQuotesPickedSizeAndEstimate() {
        XCTAssertEqual(AttachmentMediaRules.videoSizeLine(originalBytes: 20 << 20), "20 MB → about 7 MB")
        XCTAssertNil(AttachmentMediaRules.videoSizeLine(originalBytes: 1 << 20))
        XCTAssertNil(AttachmentMediaRules.videoSizeLine(originalBytes: 0))
    }

    func testBytesLabelHasNoPointlessDecimal() {
        XCTAssertEqual(AttachmentMediaRules.bytesLabel(7 << 20), "7 MB")
        XCTAssertEqual(AttachmentMediaRules.bytesLabel((3 << 20) + (512 << 10)), "3.5 MB")
        XCTAssertEqual(AttachmentMediaRules.bytesLabel(500 * 1024), "500 KB")
        XCTAssertEqual(AttachmentMediaRules.bytesLabel(0), "0 KB")
        XCTAssertEqual(AttachmentMediaRules.bytesLabel(2 << 30), "2 GB")
    }

    func testOriginalKeepsPickedFileUntouched() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("IMG_1.jpg")
        try Data("picked-bytes".utf8).write(to: file)
        let fake = FakeCompressionNative()
        fake.photoResult = Data("smaller".utf8)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try await preparer.prepare(
            AttachmentInput(fileURL: file, name: "IMG_1.jpg", mimeType: "image/jpeg"),
            quality: .original, smallerAllowed: true)
        XCTAssertTrue(prepared.usedOriginal)
        XCTAssertEqual(prepared.url, file)
        XCTAssertEqual(try Data(contentsOf: file), Data("picked-bytes".utf8))
        XCTAssertTrue(fake.photoCalls.isEmpty)
    }

    func testUnavailablePlatformKeepsPickedFileUntouched() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("IMG_1.jpg")
        try Data("picked".utf8).write(to: file)
        let fake = FakeCompressionNative()
        fake.photoResult = Data("smaller".utf8)
        let preparer = AttachmentPreparer(native: fake, available: false)
        let prepared = try await preparer.prepare(
            AttachmentInput(fileURL: file, name: "IMG_1.jpg", mimeType: "image/jpeg"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertTrue(prepared.usedOriginal)
        XCTAssertTrue(fake.photoCalls.isEmpty)
    }

    func testPhotoBecomesJPEGWithSmallerBytes() async throws {
        let fake = FakeCompressionNative()
        fake.photoResult = Data("jpeg-bytes".utf8)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try await preparer.prepare(
            AttachmentInput(data: Data(repeating: 3, count: 100), name: "IMG_9.heic", mimeType: "image/heic"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertFalse(prepared.usedOriginal)
        XCTAssertEqual(prepared.data, Data("jpeg-bytes".utf8))
        XCTAssertEqual(prepared.name, "IMG_9.jpg")
        XCTAssertEqual(fake.photoCalls.first?.keepPNG, false)
        XCTAssertEqual(fake.photoCalls.first?.maxEdge, 2560)
        XCTAssertEqual(fake.photoCalls.first?.quality ?? -1, 0.8, accuracy: 0.0001)
    }

    func testEncoderReceivesPickedBytes() async {
        let fake = FakeCompressionNative()
        fake.photoResult = Data("out".utf8)
        let preparer = AttachmentPreparer(native: fake)
        _ = try? await preparer.prepare(
            AttachmentInput(data: Data(repeating: 9, count: 1234), name: "p.jpg", mimeType: "image/jpeg"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(fake.photoCalls.first?.bytes, 1234)
    }

    func testVideoExportedToMP4NamedForUpload() async throws {
        let dir = try tempDir()
        let source = dir.appendingPathComponent("IMG_2.mov")
        try Data(repeating: 5, count: 500).write(to: source)
        let fake = FakeCompressionNative()
        fake.videoResult = (dir.appendingPathComponent("IMG_2.mp4").path, 40)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try await preparer.prepare(
            AttachmentInput(fileURL: source, name: "IMG_2.mov", mimeType: "video/quicktime"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertFalse(prepared.usedOriginal)
        XCTAssertEqual(prepared.name, "IMG_2.mp4")
        XCTAssertEqual(prepared.bytes, 40)
    }

    func testPickedFileExactlyIsNeverTouched() async throws {
        let dir = try tempDir()
        let file = dir.appendingPathComponent("clip.mov")
        try Data("exact".utf8).write(to: file)
        let fake = FakeCompressionNative()
        fake.videoResult = ("whatever", 1)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try await preparer.prepare(
            AttachmentInput(fileURL: file, name: "clip.mov", mimeType: "video/quicktime"),
            quality: .smaller, smallerAllowed: false)
        XCTAssertTrue(prepared.usedOriginal)
        XCTAssertEqual(prepared.url, file)
    }

    func testScreenshotStaysPNGAndKeepsName() async {
        let fake = FakeCompressionNative()
        fake.photoResult = Data("png-out".utf8)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try? await preparer.prepare(
            AttachmentInput(data: Data(repeating: 4, count: 100), name: "edited-screenshot.png", mimeType: "image/png"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(prepared?.name, "edited-screenshot.png")
        XCTAssertEqual(fake.photoCalls.first?.keepPNG, true)
    }

    func testFailureFallsBackToOriginalWithOneTraceLine() async {
        let fake = FakeCompressionNative()
        fake.photoError = FakeCompressionError()
        let trace = StringList()
        let preparer = AttachmentPreparer(native: fake, trace: { trace.append($0) })
        let input = AttachmentInput(data: Data("x".utf8), name: "p.jpg", mimeType: "image/jpeg")
        let prepared = try? await preparer.prepare(input, quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(prepared?.usedOriginal, true)
        XCTAssertEqual(prepared?.note, AttachmentPreparer.fallbackNote)
        let failures = trace.values.filter { $0.contains("stage=compress_failed") }
        XCTAssertEqual(failures.count, 1)
    }

    func testNothingSmallerIsSilentNotFailure() async {
        let fake = FakeCompressionNative()
        fake.photoResult = nil
        let trace = StringList()
        let preparer = AttachmentPreparer(native: fake, trace: { trace.append($0) })
        let prepared = try? await preparer.prepare(
            AttachmentInput(data: Data("x".utf8), name: "p.jpg", mimeType: "image/jpeg"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(prepared?.usedOriginal, true)
        XCTAssertNil(prepared?.note)
        XCTAssertFalse(trace.values.contains { $0.contains("compress_failed") })
    }

    func testResultNotSmallerKeepsPickedFile() async {
        let fake = FakeCompressionNative()
        fake.photoResult = Data(repeating: 1, count: 100)
        let preparer = AttachmentPreparer(native: fake)
        let prepared = try? await preparer.prepare(
            AttachmentInput(data: Data(repeating: 2, count: 10), name: "p.jpg", mimeType: "image/jpeg"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(prepared?.usedOriginal, true)
    }

    func testPhotoNeverReachesVideoExport() async {
        let fake = FakeCompressionNative()
        fake.photoResult = Data("j".utf8)
        fake.videoResult = ("v", 1)
        let preparer = AttachmentPreparer(native: fake)
        _ = try? await preparer.prepare(
            AttachmentInput(data: Data("x".utf8), name: "p.jpg", mimeType: "image/jpeg"),
            quality: .smaller, smallerAllowed: true)
        XCTAssertEqual(fake.photoCalls.count, 1)
    }

    func testPreparingLinesOneNameOrCount() {
        let single = AttachmentMediaRules.preparingLines(
            items: [(name: "a.jpg", video: false, bytes: 10)], offersSmaller: false)
        XCTAssertEqual(single.primary, "Preparing")
        XCTAssertEqual(single.detail, "a.jpg")
        let many = AttachmentMediaRules.preparingLines(
            items: [(name: "a.jpg", video: false, bytes: 10), (name: "b.mp4", video: true, bytes: 20 << 20)],
            offersSmaller: true)
        XCTAssertEqual(many.primary, "Preparing 2 files")
        XCTAssertEqual(many.detail, "20 MB → about 7 MB")
    }

    func testSmallerNameReplacesExtensionAndSanitizes() {
        XCTAssertEqual(AttachmentMediaRules.smallerName("IMG_1.heic", extension: ".jpg"), "IMG_1.jpg")
        XCTAssertEqual(AttachmentMediaRules.smallerName("noext", extension: ".mp4"), "noext.mp4")
        XCTAssertEqual(AttachmentMediaRules.smallerName("a/b:c.mov", extension: ".mp4"), "a_b_c.mp4")
    }

    func testCancelStopsNativeExportWithTokenAndDeletesLateScratch() async throws {
        let dir = try tempDir()
        let source = dir.appendingPathComponent("clip.mov")
        try Data(repeating: 6, count: 500).write(to: source)
        let scratchDir = dir.appendingPathComponent("shinphony-compress").appendingPathComponent("exp")
        try FileManager.default.createDirectory(at: scratchDir, withIntermediateDirectories: true)
        let scratch = scratchDir.appendingPathComponent("clip.mp4")
        try Data("late".utf8).write(to: scratch)
        let fake = FakeCompressionNative()
        let batch = AttachmentUploadBatch(count: 1, preparingLabel: "Preparing", names: ["clip.mov"])
        fake.exportDelay = .milliseconds(120)
        fake.onExportVideo = { _ in
            Task {
                try? await Task.sleep(for: .milliseconds(30))
                batch.cancel()
            }
        }
        fake.videoResult = (scratch.path, 4)
        let preparer = AttachmentPreparer(native: fake)
        do {
            _ = try await preparer.prepare(
                AttachmentInput(fileURL: source, name: "clip.mov", mimeType: "video/quicktime"),
                quality: .smaller, smallerAllowed: true, batch: batch)
            XCTFail("expected cancellation")
        } catch is AttachmentUploadCancelled {}
        XCTAssertEqual(fake.cancelledTokens.count, 1)
        XCTAssertTrue((fake.cancelledTokens.first ?? "").hasPrefix(batch.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: scratch.path))
    }

    // Real ImageIO photo path (platform implementation, no fake).
    func testRealPhotoCompressorDownscalesAndStripsToJPEG() throws {
        let compressor = PhotoAttachmentCompressor()
        let input = pngData(width: 4000, height: 2000)
        let output = try XCTUnwrap(try? compressor.compressPhotoSync(input, maxEdge: 2560, quality: 0.8, keepPNG: false))
        let source = CGImageSourceCreateWithData(output as CFData, nil)!
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any]
        XCTAssertEqual((props?[kCGImagePropertyPixelWidth as String] as? Int) ?? -1, 2560)
        XCTAssertEqual(CGImageSourceGetType(source) as String?, "public.jpeg")
    }

    func testRealPhotoCompressorLeavesSmallPNGUntouched() throws {
        let compressor = PhotoAttachmentCompressor()
        let input = pngData(width: 100, height: 50)
        let output = try? compressor.compressPhotoSync(input, maxEdge: 2560, quality: 0.8, keepPNG: true)
        XCTAssertNil(output)
        let jpegInput = jpegData(width: 100, height: 50)
        let jpegOutput = try XCTUnwrap(try? compressor.compressPhotoSync(jpegInput, maxEdge: 2560, quality: 0.8, keepPNG: false))
        XCTAssertFalse(jpegOutput.isEmpty)
    }

    func testPerfPreparingLinesWithin1ms() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1", "perf gate")
        let items: [(name: String, video: Bool, bytes: Int)] = (0..<9).map {
            (name: "file\($0).mov", video: $0 == 8, bytes: 20 << 20)
        }
        var sink = 0
        let start = ContinuousClock.now
        for _ in 0..<10_000 {
            sink += AttachmentMediaRules.preparingLines(items: items, offersSmaller: true).primary.count
        }
        let elapsed = ContinuousClock.now - start
        let perCallMicros = Double(elapsed.components.seconds * 1_000_000 + elapsed.components.attoseconds / 1_000_000_000_000) / 10_000
        print("PERF_BUDGET preparingLinesPerCallMicros=\(perCallMicros) sink=\(sink)")
        XCTAssertLessThan(perCallMicros, 1000)
    }

    private func pngData(width: Int, height: Int) -> Data { makeImageData(width: width, height: height, type: UTType.png) }
    private func jpegData(width: Int, height: Int) -> Data { makeImageData(width: width, height: height, type: UTType.jpeg) }

    private func makeImageData(width: Int, height: Int, type: UTType) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = ctx.makeImage()!
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
        return data as Data
    }
}
