import Foundation
import XCTest
@testable import Sessions

final class HcListTests: XCTestCase {
    func testParseListJSONFlattenedSchemaWhereParent() {
        let rows = HcProvider.parseListJSON(
            "{\"hidden_finished\":2,"
            + "\"machines\":[{\"name\":\"example\",\"state\":\"connected\"}],"
            + "\"terminals\":[{\"address\":\"t1jv\",\"agent\":\"claude-code\","
            + "\"cwd\":\"/srv/app\",\"state\":\"live\",\"turn\":204,"
            + "\"where\":\"Shinphony / 1\"},"
            + "{\"address\":\"t1mk\",\"agent\":\"pi\",\"name\":\"pi-tree-r1\","
            + "\"parent\":\"t1jv\",\"state\":\"live\",\"status\":\"done\","
            + "\"turn\":3,\"where\":\"Shinphony / 1\"}]}")
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows.first?.address, "t1jv")
        XCTAssertEqual(rows.first?.space, "Shinphony")
        XCTAssertEqual(rows.first?.agent, "Claude Code")
        XCTAssertNil(rows.first?.activity)
        XCTAssertEqual(rows.last?.parent, "t1jv")
        XCTAssertEqual(rows.last?.activity, "done")
    }

    func testParseListJSONRejectsNonListOrOversizedPayload() {
        XCTAssertTrue(HcProvider.parseListJSON("{\"terminals\":\"nope\"}").isEmpty)
        XCTAssertTrue(HcProvider.parseListJSON("not json").isEmpty)
        XCTAssertTrue(HcProvider.parseListJSON("{\"terminals\":[]}").isEmpty)
    }

    func testListCommandReadOnlyQuotesSession() throws {
        let command = try HcProvider.listCommand(session: "o'brien")
        XCTAssertTrue(command.contains("ls --json"))
        XCTAssertTrue(command.contains("'o'\\''brien'"))
        XCTAssertFalse(command.contains("attach"))
        XCTAssertThrowsError(try HcProvider.listCommand(socket: "bad socket"))
    }
}
