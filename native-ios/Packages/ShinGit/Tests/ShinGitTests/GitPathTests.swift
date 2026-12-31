import XCTest
@testable import ShinGit

final class GitPathTests: XCTestCase {
    func testNormalizeWindowsAndPosixRoots() {
        XCTAssertEqual(GitPath.normalize(""), "/")
        XCTAssertEqual(GitPath.normalize("."), "/")
        XCTAssertEqual(GitPath.normalize("/repo/"), "/repo")
        XCTAssertEqual(GitPath.normalize("/"), "/")
        XCTAssertEqual(GitPath.normalize("C:/repo/src/"), "C:/repo/src")
        XCTAssertEqual(GitPath.normalize(#"C:\repo\src\"#), #"C:\repo\src"#)
        XCTAssertEqual(GitPath.normalize("C:/"), "C:/")
        XCTAssertTrue(GitPath.isWindows(#"\\server\share\repo"#))
        XCTAssertFalse(GitPath.isWindows("/repo"))
    }

    func testParentSwitchesRootsOnBothPlatforms() {
        XCTAssertEqual(GitPath.parent("/repo/src"), "/repo")
        XCTAssertEqual(GitPath.parent("/repo"), "/")
        XCTAssertEqual(GitPath.parent("/"), "/")
        XCTAssertEqual(GitPath.parent("C:/Users/tester/repo/src"), "C:/Users/tester/repo")
        XCTAssertEqual(GitPath.parent("C:/Users"), "C:/")
        XCTAssertEqual(GitPath.parent(#"C:\Users\tester\repo"#), #"C:\Users\tester"#)
        XCTAssertEqual(GitPath.join("C:/Users/tester", "repo"), "C:/Users/tester/repo")
        XCTAssertEqual(GitPath.join("/home/tester", "repo"), "/home/tester/repo")
    }

    func testRootPresetsMergeAndPreferFirstPath() {
        let options = GitRootOption.presets(
            tmuxDirectory: "/repo/tmux",
            terminalDirectory: "/repo/terminal",
            pwd: "/repo/terminal",
            workspacePath: "/repo",
            home: "/home/tester",
            root: "/"
        )
        XCTAssertEqual(options.map(\.label), ["tmux", "Terminal", "Workspace", "Home", "Root"])
        XCTAssertEqual(options[1].path, "/repo/terminal")
        let windows = GitRootOption.presets(terminalDirectory: #"C:\Users\tester\repo\src"#)
        XCTAssertEqual(windows.first?.path, #"C:\Users\tester\repo\src"#)
        XCTAssertEqual(windows.last, GitRootOption(label: "Root", path: "/"))
    }
}
