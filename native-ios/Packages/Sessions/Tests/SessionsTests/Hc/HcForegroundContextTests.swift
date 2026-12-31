import Foundation
import XCTest
@testable import Sessions

/// #958 PR C (F5): the live `(cwd, foreground program)` of one hc terminal, read at tap time from `terminal.list`
/// or `hc ls --json`, keeping the raw `foreground.name` that `targetFromRow` folds into `agent`.
final class HcForegroundContextTests: XCTestCase {
    private func listResult(_ rows: [[String: Any]]) -> [String: Any] { ["terminals": rows] }

    func testForegroundCwdAndProgramComeFromTheAddressedRowKeepingTheRawName() {
        let result = listResult([
            ["address": "t1", "state": "live", "cwd": "/a",
             "foreground": ["argv": ["/usr/local/bin/agy", "--resume"], "name": "node", "cwd": "/b"],
             "status": ["app": "agy"]],
            ["address": "t2", "state": "live", "cwd": "/c",
             "foreground": ["argv": ["/bin/zsh", "-l"], "name": "zsh", "cwd": "/c"]],
        ])
        let context = HcProvider.parseForegroundContext(result, address: "t1")
        XCTAssertEqual(context, HcForegroundContext(address: "t1", cwd: "/b", foregroundName: "node", program: "agy"))
        XCTAssertEqual(HcProvider.parseForegroundContext(result, address: "t2")?.program, "zsh")
        XCTAssertNil(HcProvider.parseForegroundContext(result, address: "t9"))
    }

    func testRowCwdIsTheFallbackAndUnsafePathsAreDropped() {
        let result = listResult([
            ["address": "t1", "state": "live", "cwd": "/srv/app", "foreground": ["name": "ssh", "cwd": "relative"]],
            ["address": "t2", "state": "live", "cwd": "/srv/x\u{202e}y", "foreground": ["name": "zsh"]],
        ])
        XCTAssertEqual(HcProvider.parseForegroundContext(result, address: "t1"),
                       HcForegroundContext(address: "t1", cwd: "/srv/app", foregroundName: "ssh", program: "ssh"))
        XCTAssertNil(HcProvider.parseForegroundContext(result, address: "t2")?.cwd)
    }

    func testFederatedAddressMatchesExactlyAndWindowsArgvBasenames() {
        let result = listResult([
            ["address": "devbox/t7", "state": "live",
             "foreground": ["argv": ["C:\\Windows\\System32\\OpenSSH\\ssh.exe", "box"], "name": "ssh.exe",
                            "cwd": "C:\\Users\\me"]],
        ])
        XCTAssertNil(HcProvider.parseForegroundContext(result, address: "t7"))
        let context = HcProvider.parseForegroundContext(result, address: "devbox/t7")
        XCTAssertEqual(context?.program, "ssh.exe")
        XCTAssertEqual(context?.foregroundName, "ssh.exe")
    }

    func testListJSONTextFormIsParsedTooAndGarbageIsNil() {
        let raw = "{\"terminals\":[{\"address\":\"t1jv\",\"cwd\":\"/srv/app\",\"state\":\"live\","
            + "\"foreground\":{\"name\":\"claude\",\"cwd\":\"/srv/app/sub\"}}]}"
        XCTAssertEqual(HcProvider.parseForegroundContext(listJSON: raw, address: "t1jv"),
                       HcForegroundContext(address: "t1jv", cwd: "/srv/app/sub", foregroundName: "claude", program: "claude"))
        XCTAssertNil(HcProvider.parseForegroundContext(listJSON: "not json", address: "t1jv"))
        XCTAssertNil(HcProvider.parseForegroundContext(listJSON: "{\"terminals\":\"x\"}", address: "t1jv"))
    }
}
