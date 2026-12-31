import XCTest
@testable import FilesUI

final class FilePreviewClassificationTests: XCTestCase {
    func testClassifiesCommonRemoteFilePreviewTypes() {
        XCTAssertEqual(remoteFilePreviewType(for: "README.md"), .markdown)
        XCTAssertEqual(remoteFilePreviewType(for: "photo.PNG"), .image)
        XCTAssertEqual(remoteFilePreviewType(for: "clip.mp4"), .video)
        XCTAssertEqual(remoteFilePreviewType(for: "voice.FLAC"), .audio)
        XCTAssertEqual(remoteFilePreviewType(for: "manual.pdf"), .pdf)
        XCTAssertEqual(remoteFilePreviewType(for: "archive.tgz"), .archive)
        XCTAssertEqual(remoteFilePreviewType(for: "notes.unknown"), .text)
    }

    func testClassifiesSVGAsCodeForEditableXMLPreview() {
        XCTAssertEqual(remoteFilePreviewType(for: "logo.svg"), .code)
        XCTAssertEqual(remoteFilePreviewType(for: "ICON.SVG"), .code)
    }

    func testMarksNonTextMediaAndPackagePreviewsForLocalOpen() {
        for type in [FilePreviewType.video, .audio, .pdf, .archive] {
            XCTAssertTrue(remoteFilePreviewOpensLocally(type), "\(type)")
        }
        for type in [FilePreviewType.text, .code, .markdown, .image] {
            XCTAssertFalse(remoteFilePreviewOpensLocally(type), "\(type)")
        }
    }
}
