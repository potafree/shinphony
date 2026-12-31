import Foundation
import XCTest
@testable import Inventory

final class SessionKeyTests: XCTestCase {
    func testAppDerivesEveryKeyHookPins() {
        let data = try! Data(contentsOf: FixturePaths.sessionKeys)
        let obj = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
        let keys = obj["keys"] as! [[String: Any]]
        XCTAssertFalse(keys.isEmpty)
        for entry in keys {
            XCTAssertEqual(
                agentSessionKey(agent: entry["agent"] as! String, thread: entry["thread"] as! String),
                entry["session"] as! String
            )
        }
    }

    func testRouteNamesSessionWithoutThreadNamesNone() {
        let route = AgentRouteContext.fromRoute([
            "multiplexer": "hc", "route": "ev1", "agent": "claude",
            "thread": "a1431400-0000-4000-8000-000000000001",
        ])
        XCTAssertEqual(route?.agentSession, "3d1c25ed3d987a5f3c7bef99e08c918c")
        let noThread = AgentRouteContext.fromRoute([
            "multiplexer": "hc", "route": "ev1", "agent": "claude",
        ])
        XCTAssertNil(noThread?.agentSession)
    }

    func testPlaintextRouteFromAnyAgentAccepted() {
        let ctx = AgentRouteContext.parsePlaintext([
            "version": 1, "agent": "claude", "multiplexer": "hc",
            "thread": "a1431400-0000-4000-8000-000000000001", "route": "ev1",
            "binary": String(repeating: "a", count: 64),
        ])
        XCTAssertNotNil(ctx)
        XCTAssertEqual(ctx!.agentSession, "3d1c25ed3d987a5f3c7bef99e08c918c")
        let bad = AgentRouteContext.parsePlaintext([
            "version": 1, "agent": "claude code", "multiplexer": "hc",
            "thread": "t", "route": "ev1", "binary": String(repeating: "a", count: 64),
        ])
        XCTAssertNil(bad)
    }

    func testNotificationNamesSessionByDetailsSession() {
        XCTAssertEqual(parseAgentSessionKey("3d1c25ed3d987a5f3c7bef99e08c918c"), "3d1c25ed3d987a5f3c7bef99e08c918c")
        XCTAssertNil(parseAgentSessionKey("not a key"))
        XCTAssertNil(parseAgentSessionKey(nil))
    }

    func testInventoryRowWithAgentThreadNamesSession() {
        let raw = FixturePaths.inventoryFixture("all-states.json")
        let inventory = AgentInventory.parseOutput(raw, hostId: "mac")!
        let keyed = inventory.conversations.filter { $0.agentSession != nil }
        XCTAssertFalse(keyed.isEmpty)
        XCTAssertTrue(keyed.compactMap(\.agentSession).contains("3d1c25ed3d987a5f3c7bef99e08c918c"))
        for row in keyed {
            XCTAssertEqual(row.paneKey, "session:\(row.agentSession!)")
        }
    }
}
