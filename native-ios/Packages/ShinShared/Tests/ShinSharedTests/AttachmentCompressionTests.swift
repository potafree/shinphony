import Foundation
import XCTest
@testable import ShinSharedShared

final class AttachmentCompressionTests: XCTestCase {
  func testTargetSizeCapsLongEdge() {
    let size = AttachmentCompression.targetSize(CGSize(width: 5120, height: 2560), maxEdge: 2560)
    XCTAssertEqual(size.width, 2560)
    XCTAssertEqual(size.height, 1280)
  }

  func testTargetSizeNeverEnlarges() {
    let size = AttachmentCompression.targetSize(CGSize(width: 800, height: 600), maxEdge: 2560)
    XCTAssertEqual(size.width, 800)
    XCTAssertEqual(size.height, 600)
  }

  func testTargetSizePortraitAndRoundingFloor() {
    let size = AttachmentCompression.targetSize(CGSize(width: 100, height: 10000), maxEdge: 100)
    XCTAssertEqual(size.width, 1)
    XCTAssertEqual(size.height, 100)
  }

  func testTargetSizeNonFiniteOrEmptyIsZero() {
    XCTAssertEqual(AttachmentCompression.targetSize(CGSize(width: 0, height: 0), maxEdge: 2560), CGSize(width: 0, height: 0))
    XCTAssertEqual(AttachmentCompression.targetSize(CGSize(width: Double.infinity, height: 10), maxEdge: 2560), CGSize(width: 0, height: 0))
    XCTAssertEqual(AttachmentCompression.targetSize(CGSize(width: Double.nan, height: 10), maxEdge: 2560), CGSize(width: 0, height: 0))
    XCTAssertEqual(AttachmentCompression.targetSize(CGSize(width: -5, height: 10), maxEdge: 2560).width, 1)
  }

  func testClampedQualityDefaultsAndClamps() {
    XCTAssertEqual(AttachmentCompression.clampedQuality(nil), 0.8)
    XCTAssertEqual(AttachmentCompression.clampedQuality(0.05), 0.1)
    XCTAssertEqual(AttachmentCompression.clampedQuality(1.5), 1)
    XCTAssertEqual(AttachmentCompression.clampedQuality(0.5), 0.5)
    XCTAssertEqual(AttachmentCompression.defaultMaxEdge, 2560)
    XCTAssertEqual(AttachmentCompression.defaultQuality, 0.8)
  }

  func testSafeNameSanitizesAndBounds() {
    XCTAssertEqual(AttachmentCompression.safeName("", extension: "mp4"), "attachment.mp4")
    XCTAssertEqual(AttachmentCompression.safeName("  ", extension: "mp4"), "attachment.mp4")
    XCTAssertEqual(AttachmentCompression.safeName("my clip!.mp4", extension: "mp4"), "my clip_.mp4")
    XCTAssertFalse(AttachmentCompression.safeName("../evil.mp4", extension: "mp4").contains("/"))
    XCTAssertEqual(AttachmentCompression.safeName(".", extension: "mp4"), "attachment.mp4")
    XCTAssertEqual(AttachmentCompression.safeName("..", extension: "mp4"), "attachment.mp4")
    XCTAssertEqual(AttachmentCompression.safeName(String(repeating: "a", count: 200), extension: "mp4").count, 120)
  }

  func testScratchFileRoundTripAndRemoval() throws {
    let url = try AttachmentCompression.scratchFile(named: "clip.mp4")
    XCTAssertTrue(url.path.contains("shinphony-compress"), url.path)
    XCTAssertEqual(url.lastPathComponent, "clip.mp4")
    try Data("x".utf8).write(to: url)
    AttachmentCompression.removeScratch(url)
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    XCTAssertFalse(FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path))
  }
}
