import Foundation
import XCTest
@testable import AppWiring

final class ImageOpenWiringTests: XCTestCase {
    func testImagePathActionRoutesToPreviewAndOtherPathsToFiles() {
        XCTAssertEqual(
            TerminalImagePathWiring.route(linkAction: .showInFiles("/a/b.png")),
            .previewImage("/a/b.png"))
        XCTAssertEqual(
            TerminalImagePathWiring.route(linkAction: .showInFiles("~/shots/a.JPEG")),
            .previewImage("~/shots/a.JPEG"))
        XCTAssertEqual(
            TerminalImagePathWiring.route(linkAction: .showInFiles("/a/dir")),
            .openInFiles("/a/dir"))
        XCTAssertEqual(
            TerminalImagePathWiring.route(linkAction: .showInFiles("~/notes.txt")),
            .openInFiles("~/notes.txt"))
    }

    func testIsImagePathHandlesFileURLsCaseAndExtensions() {
        XCTAssertTrue(TerminalImagePathWiring.isImagePath("file:///tmp/a.png"))
        XCTAssertTrue(TerminalImagePathWiring.isImagePath("/tmp/a.HEIC"))
        XCTAssertTrue(TerminalImagePathWiring.isImagePath("~/shots/a.svg"))
        XCTAssertFalse(TerminalImagePathWiring.isImagePath("/tmp/a.txt"))
        XCTAssertFalse(TerminalImagePathWiring.isImagePath("/tmp/dir"))
        XCTAssertFalse(TerminalImagePathWiring.isImagePath(""))
    }
}
