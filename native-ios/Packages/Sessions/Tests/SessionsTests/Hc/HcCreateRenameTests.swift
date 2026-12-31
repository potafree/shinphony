import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class HcCreateRenameTests: XCTestCase {
    private func row(address: String = "t1", name: String? = nil) -> [String: Any] {
        var row: [String: Any] = [
            "address": address,
            "created_ms": 100,
            "state": "live",
            "pid": 42,
            "reason": NSNull(),
            "labels": ["where": "Shinphony / 1"],
            "foreground": ["argv": ["/bin/zsh", "-l"], "name": "zsh", "cwd": "/srv/app"],
            "cwd": "/srv/app",
        ]
        if let name { row["name"] = name }
        return row
    }

    func testTerminalRenameRequestParams() throws {
        let params = try HcProvider.renameParams(address: "t1", name: "Deploy logs")
        XCTAssertEqual(params["terminal"] as? String, "t1")
        XCTAssertEqual(params["name"] as? String, "Deploy logs")
        let trimmed = try HcProvider.renameParams(address: "t2", name: "  Release shell  ")
        XCTAssertEqual(trimmed["name"] as? String, "Release shell")
        XCTAssertThrowsError(try HcProvider.renameParams(address: "a/b/t1", name: "x")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidAddress)
        }
        XCTAssertThrowsError(try HcProvider.renameParams(address: "t1", name: "   ")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidName)
        }
        XCTAssertThrowsError(try HcProvider.renameParams(address: "t1", name: "a\nb")) {
            XCTAssertEqual($0 as? HcProviderError, .invalidName)
        }
    }

    func testTerminalRenameReplyParsesAsTerminal() throws {
        let renamed = try XCTUnwrap(HcProvider.parseRenameReply(
            row(address: "t1", name: "Deploy logs"), coreId: "core-a", windows: false))
        XCTAssertEqual(renamed.name, "t1")
        XCTAssertEqual(renamed.displayName, "Deploy logs")
        XCTAssertEqual(renamed.title, "Deploy logs")
        XCTAssertTrue(renamed.hasHcIdentity)
        var finished = row(address: "t1", name: "Deploy logs")
        finished["state"] = "finished"
        XCTAssertNil(HcProvider.parseRenameReply(
            finished, coreId: "core-a", windows: false))
    }

    func testRunReplyParsesAsTerminal() throws {
        let created = try XCTUnwrap(HcProvider.parseRunReply(
            row(address: "t9", name: "shell-1"), coreId: "core-a", windows: false))
        XCTAssertEqual(created.name, "t9")
        XCTAssertEqual(created.hcCreatedMs, 100)
        XCTAssertNil(HcProvider.parseRunReply(["address": "t9"], coreId: "core-a", windows: false))
    }
}
