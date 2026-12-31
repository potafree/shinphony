import Foundation
import XCTest
@testable import ShinFiles

final class RemotePathTests: XCTestCase {
    func testJoinNormalizeParentTable() {
        let rows: [(String, String)] = [
            (RemotePath.join("/srv/app", "README.md"), "/srv/app/README.md"),
            (RemotePath.join("/srv/app/", "README.md"), "/srv/app/README.md"),
            (RemotePath.join("/", "README.md"), "/README.md"),
            (RemotePath.join(".", "README.md"), "README.md"),
            (RemotePath.sibling("/srv/app/old.txt", "new.txt"), "/srv/app/new.txt"),
            (RemotePath.sibling("/old.txt", "new.txt"), "/new.txt"),
            (RemotePath.sibling("old.txt", "new.txt"), "new.txt"),
            (RemotePath.parent("/srv/app"), "/srv"),
            (RemotePath.parent("/srv/app/"), "/srv"),
            (RemotePath.parent("app"), "/"),
            (RemotePath.normalize("/srv/app/"), "/srv/app"),
            (RemotePath.normalize("."), "/"),
            (RemotePath.normalize(""), "/"),
            (RemotePath.normalize("/"), "/"),
            (RemotePath.parent("/"), "/"),
            (RemotePath.parent("."), "/"),
        ]
        XCTAssertGreaterThanOrEqual(rows.count, 10)
        for (actual, expected) in rows { XCTAssertEqual(actual, expected) }
    }

    func testWindowsBackslashSeparators() {
        XCTAssertEqual(RemotePath.join("C:\\Users\\tester", "README.md"), "C:\\Users\\tester\\README.md")
        XCTAssertEqual(RemotePath.sibling("C:\\Users\\tester\\old.txt", "new.txt"), "C:\\Users\\tester\\new.txt")
        XCTAssertEqual(RemotePath.parent("C:\\Users\\tester\\repo"), "C:\\Users\\tester")
        XCTAssertEqual(RemotePath.normalize("C:\\Users\\tester\\"), "C:\\Users\\tester")
    }

    func testWindowsDriveWithBackslashRoot() {
        XCTAssertEqual(RemotePath.join("C:\\", "README.md"), "C:\\README.md")
        XCTAssertEqual(RemotePath.parent("C:\\Users"), "C:\\")
        XCTAssertEqual(RemotePath.parent("C:\\"), "C:\\")
        XCTAssertEqual(RemotePath.normalize("C:\\"), "C:\\")
        XCTAssertEqual(RemotePath.sibling("C:\\old.txt", "new.txt"), "C:\\new.txt")
    }

    func testWindowsDriveWithForwardSlash() {
        XCTAssertEqual(RemotePath.join("C:/Users/tester", "README.md"), "C:/Users/tester/README.md")
        XCTAssertTrue(RemotePath.isWindowsPath("C:/Users/tester"))
        XCTAssertTrue(RemotePath.isAbsolute("C:/Users/tester"))
    }

    func testWindowsUNCPath() {
        XCTAssertEqual(RemotePath.join("\\\\server\\share", "repo"), "\\\\server\\share\\repo")
        XCTAssertEqual(RemotePath.parent("\\\\server\\share\\repo"), "\\\\server\\share\\")
        XCTAssertEqual(RemotePath.parent("\\\\server\\share\\"), "\\\\server\\share\\")
        XCTAssertEqual(RemotePath.sibling("\\\\server\\share\\old.txt", "new.txt"), "\\\\server\\share\\new.txt")
        XCTAssertTrue(RemotePath.isWindowsPath("\\\\server\\share\\repo"))
    }

    func testJoinsAndRenamesRemotePathsWithoutLocalPathAssumptions() {
        XCTAssertEqual(RemotePath.sftpPathCandidates("/srv/app"), ["/srv/app"])
        XCTAssertEqual(RemotePath.sftpPathCandidates("C:\\Users\\tester\\repo"), ["C:\\Users\\tester\\repo", "/C:/Users/tester/repo"])
        XCTAssertEqual(RemotePath.sftpPathCandidates("C:/Users/tester/repo"), ["C:/Users/tester/repo", "/C:/Users/tester/repo"])
        XCTAssertEqual(RemotePath.sftpPathCandidates("C:\\"), ["C:\\", "/C:/"])
        XCTAssertEqual(RemotePath.sftpPathCandidates("\\\\server\\share\\repo"), ["\\\\server\\share\\repo", "//server/share/repo"])
    }

    func testRemotePathOperationsNeverAliasWhitespaceBearingNames() {
        for name in [" file", "file ", " file ", " "] {
            let path = RemotePath.join("/root ", name)
            XCTAssertEqual(path, "/root /\(name)")
            XCTAssertEqual(RemotePath.sftpPathCandidates(path), [path])
            XCTAssertEqual(RemotePath.normalize(path), path)
            XCTAssertEqual(RemotePath.parent("\(path)/child "), path)
            XCTAssertEqual(RemotePath.sibling(path, " next "), "/root / next ")
        }
        XCTAssertEqual(RemotePath.join("relative ", "file "), "relative /file ")
        XCTAssertEqual(RemotePath.join("/root", "C:\\report"), "/root/C:\\report")
        XCTAssertEqual(RemotePath.join(".", "C:\\report"), "./C:\\report")
        XCTAssertEqual(RemotePath.sftpPathCandidates("relative /file "), ["relative /file "])
    }

    func testRemoteFileNamesRetainSignificantWhitespace() {
        let ordinary = RemotePath.join("/fixture", "important")
        let trailingSpace = RemotePath.join("/fixture", "important ")
        XCTAssertEqual(trailingSpace, "/fixture/important ")
        XCTAssertNotEqual(trailingSpace, ordinary)
    }

    func testPosixNameThatLooksLikeWindowsPathStaysRelativeUnderDot() {
        XCTAssertEqual(RemotePath.join(".", "C:\\report"), "./C:\\report")
        XCTAssertFalse(RemotePath.isWindowsPath("/root/C:\\report"))
    }

    func testFormatsRemoteFileMetadataLikeOriginalBrowserRows() {
        let date = Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: 28, hour: 9, minute: 7))!
        let entry = RemoteEntry(name: "deploy.sh", path: "/srv/app/deploy.sh", kind: .file, size: 42, modified: date, permissions: 0x81ed)
        XCTAssertEqual(entry.formattedPermissions, "0755")
        XCTAssertTrue(entry.detail.hasPrefix("0755  42 bytes  "))
        XCTAssertTrue(entry.detail.hasSuffix("09:07"))
        let unknown = RemoteEntry(name: "unknown", path: "/srv/app/unknown", kind: .other)
        XCTAssertEqual(unknown.formattedPermissions, "")
        XCTAssertEqual(unknown.detail, "")
    }

    func testExpandingHomeJoinsBareHomeAndBareTilde() {
        XCTAssertEqual(RemotePath.expandingHome("~/a.jpg", home: "/Users/u"), "/Users/u/a.jpg")
        XCTAssertEqual(RemotePath.expandingHome("~", home: "/Users/u"), "/Users/u")
        XCTAssertEqual(RemotePath.expandingHome("~/shots/a.jpg", home: "/Users/u"), "/Users/u/shots/a.jpg")
        XCTAssertEqual(RemotePath.expandingHome("/abs/a.jpg", home: "/Users/u"), "/abs/a.jpg")
        XCTAssertEqual(RemotePath.expandingHome("relative/a.jpg", home: "/Users/u"), "relative/a.jpg")
        XCTAssertEqual(RemotePath.expandingHome("~other/a.jpg", home: "/Users/u"), "~other/a.jpg")
        XCTAssertEqual(RemotePath.expandingHome("/Users/u", home: "/Users/u"), "/Users/u")
    }
}
