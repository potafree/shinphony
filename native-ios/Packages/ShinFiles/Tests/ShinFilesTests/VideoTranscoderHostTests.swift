import AVFoundation
import CryptoKit
import Foundation
import XCTest
@testable import ShinFiles
@testable import ShinVideoTranscoder

/// Host check for the native transcoder (VIDC, #593): driven by
/// native-ios/tool/video_transcode_test.sh, which generates a synthetic
/// 1206×2622 12.8 Mbit/s clip and points NR52_VIDEO_SRC at it. Without the
/// env var the case skips.
final class VideoTranscoderHostTests: XCTestCase {
    func testNativeTranscoderOnSyntheticClip() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["NR52_VIDEO_SRC"] != nil, "set NR52_VIDEO_SRC via native-ios/tool/video_transcode_test.sh")
        let source = URL(fileURLWithPath: env["NR52_VIDEO_SRC"]!)
        let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appending(path: "NR52video-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        func sha256(_ url: URL) -> String {
            SHA256.hash(data: try! Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
        }
        let sourceHashBefore = sha256(source)
        let sourceBytes = (try FileManager.default.attributesOfItem(atPath: source.path)[.size] as? NSNumber)?.intValue ?? 0
        XCTAssertGreaterThan(sourceBytes, 0)

        for hevc in [true, false] {
            let out = dir.appendingPathComponent(hevc ? "out-hevc.mp4" : "out-h264.mp4")
            let started = ContinuousClock.now
            let outcome = VideoTranscoder(source: source, output: out, allowHevc: hevc).run()
            let elapsed = ContinuousClock.now - started
            guard case .completed = outcome else {
                XCTFail("\(hevc ? "HEVC" : "H.264") export did not complete: \(outcome)")
                continue
            }
            let asset = AVURLAsset(url: out)
            let dims = asset.tracks(withMediaType: .video).first?.naturalSize ?? .zero
            let bytes = (try FileManager.default.attributesOfItem(atPath: out.path)[.size] as? NSNumber)?.intValue ?? 0
            let ratio = Double(bytes) / Double(sourceBytes)
            print("MEASURE \(hevc ? "HEVC" : "H.264") \(Int(dims.width))x\(Int(dims.height)) \(bytes) of \(sourceBytes) (\(String(format: "%.1f", ratio * 100))%) in \(elapsed)")
            XCTAssertLessThanOrEqual(max(dims.width, dims.height), 1920)
            XCTAssertLessThanOrEqual(min(dims.width, dims.height), 1080)
            XCTAssertLessThanOrEqual(ratio, 0.40)
            XCTAssertEqual(asset.tracks(withMediaType: .audio).count, 1)
        }

        // Original is byte-identical after both exports.
        XCTAssertEqual(sha256(source), sourceHashBefore)

        // Cancel through the exporter registry: stops fast, no scratch left.
        let compressRoot = FileManager.default.temporaryDirectory.appendingPathComponent("shinphony-compress")
        let before = Set((try? FileManager.default.contentsOfDirectory(atPath: compressRoot.path)) ?? [])
        let exporter = VideoAttachmentExporter()
        let token = "nr52-cancel-test"
        let exportTask = Task { try await exporter.exportVideo(path: source.path, name: "cancel-clip.mp4", cancelToken: token) }
        try await Task.sleep(for: .milliseconds(100))
        let cancelStart = ContinuousClock.now
        await exporter.cancelVideoExport(token)
        let result = try await exportTask.value
        let cancelElapsed = ContinuousClock.now - cancelStart
        print("MEASURE cancel \(cancelElapsed) result=\(String(describing: result))")
        XCTAssertNil(result)
        XCTAssertLessThan(cancelElapsed, .seconds(2))
        let after = Set((try? FileManager.default.contentsOfDirectory(atPath: compressRoot.path)) ?? [])
        for leftover in after.subtracting(before) {
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: compressRoot.appendingPathComponent(leftover).path)) ?? []
            print("MEASURE leftover dir=\(leftover) contents=\(contents)")
        }
        XCTAssertEqual(after, before, "cancel left scratch behind: \(after.subtracting(before))")
    }
}
