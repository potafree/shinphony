import Foundation
import XCTest
@testable import Inventory

final class MissingFieldTests: XCTestCase {
    private func richConversation() -> [String: Any] {
        [
            "id": "rich", "title": "rich title", "mux": "hc",
            "group": ["name": "space1", "kind": "hcSpace"],
            "directory": "/Users/me/repos/Shinphony", "agent": "claude", "kind": "agent",
            "state": "working", "stateSource": "hook", "since": 1763200000,
            "message": "a question", "parent": "p1",
            "route": ["multiplexer": "hc", "route": "ev1", "session": "sess", "window": "t1", "agent": "claude", "thread": "thread1"],
            "session": "rowsess", "window": "rowwin",
        ]
    }

    private func richTop() -> [String: Any] {
        ["schema": 1, "generatedAt": 1763250000, "errors": ["hc_unavailable"], "conversations": [richConversation()]]
    }

    private func parseRow(_ row: [String: Any], top: Bool = true) -> AgentConversation {
        let doc: [String: Any] = top ? ["schema": 1, "generatedAt": 1763250000, "conversations": [row]] : richTop()
        let data = try! JSONSerialization.data(withJSONObject: doc)
        let inv = AgentInventory.parse(data, hostId: "h")!
        return inv.conversations[0]
    }

    func testMissinguniquelyDerivedId() {
        var dict = richConversation()
        dict.removeValue(forKey: "id")
        let row = parseRow(dict)
        XCTAssertEqual(row.id.hasPrefix("c_"), true); XCTAssertNotEqual(row.id, "rich")
    }

    func testMissingtitleFallsBackToSession() {
        var dict = richConversation()
        dict.removeValue(forKey: "title")
        let row = parseRow(dict)
        XCTAssertEqual(row.title, "sess")
    }

    func testMissingmuxDefaultsShell() {
        var dict = richConversation()
        dict.removeValue(forKey: "mux")
        let row = parseRow(dict)
        XCTAssertEqual(row.mux, "shell")
    }

    func testMissinggroupIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "group")
        let row = parseRow(dict)
        XCTAssertNil(row.group)
    }

    func testMissingdirectoryIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "directory")
        let row = parseRow(dict)
        XCTAssertNil(row.directory); XCTAssertNil(row.folderName)
    }

    func testMissingagentIsNilButKindStays() {
        var dict = richConversation()
        dict.removeValue(forKey: "agent")
        let row = parseRow(dict)
        XCTAssertNil(row.agent); XCTAssertEqual(row.kind, "agent")
    }

    func testMissingkindIsNilDerivedRule() {
        var dict = richConversation()
        dict.removeValue(forKey: "kind")
        let row = parseRow(dict)
        XCTAssertNil(row.kind); XCTAssertFalse(row.isShell)
    }

    func testMissingstateUnknown() {
        var dict = richConversation()
        dict.removeValue(forKey: "state")
        let row = parseRow(dict)
        XCTAssertEqual(row.state, .unknown)
    }

    func testMissingstateSourceNone() {
        var dict = richConversation()
        dict.removeValue(forKey: "stateSource")
        let row = parseRow(dict)
        XCTAssertEqual(row.stateSource, .none)
    }

    func testMissingsinceIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "since")
        let row = parseRow(dict)
        XCTAssertNil(row.since)
    }

    func testMissingmessageIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "message")
        let row = parseRow(dict)
        XCTAssertNil(row.message)
    }

    func testMissingparentIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "parent")
        let row = parseRow(dict)
        XCTAssertNil(row.parent)
    }

    func testMissingrouteIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "route")
        let row = parseRow(dict)
        XCTAssertNil(row.route); XCTAssertEqual(row.session, "rowsess")
    }

    func testMissingsessionFromRouteStill() {
        var dict = richConversation()
        dict.removeValue(forKey: "session")
        let row = parseRow(dict)
        XCTAssertEqual(row.session, "sess")
    }

    func testMissingwindowIsNil() {
        var dict = richConversation()
        dict.removeValue(forKey: "window")
        var route = dict["route"] as! [String: Any]
        route.removeValue(forKey: "window")
        dict["route"] = route
        let row = parseRow(dict)
        XCTAssertNil(row.window)
    }

    func testMissingGroupName() {
        var dict = richConversation()
        var group = dict["group"] as! [String: Any]
        group.removeValue(forKey: "name")
        dict["group"] = group
        let row = parseRow(dict)
        XCTAssertNil(row.group)
    }

    func testMissingGroupKind() {
        var dict = richConversation()
        var group = dict["group"] as! [String: Any]
        group.removeValue(forKey: "kind")
        dict["group"] = group
        let row = parseRow(dict)
        XCTAssertEqual(row.group?.kind, "other")
    }

    func testMissingTopErrors() {
        let withErrors = try! JSONSerialization.data(withJSONObject: richTop())
        XCTAssertEqual(AgentInventory.parse(withErrors, hostId: "h")!.errors, ["hc_unavailable"])
        var top = richTop()
        top.removeValue(forKey: "errors")
        let data = try! JSONSerialization.data(withJSONObject: top)
        XCTAssertTrue(AgentInventory.parse(data, hostId: "h")!.errors.isEmpty)
    }

    func testRichRowSanity() {
        let row = parseRow(richConversation())
        XCTAssertEqual(row.id, "rich")
        XCTAssertEqual(row.title, "rich title")
        XCTAssertEqual(row.mux, "hc")
        XCTAssertEqual(row.group?.name, "space1")
        XCTAssertEqual(row.agent, "claude")
        XCTAssertEqual(row.state, .working)
        XCTAssertEqual(row.since, Date(timeIntervalSince1970: 1763200000))
        XCTAssertEqual(row.window, "t1")
    }
}
