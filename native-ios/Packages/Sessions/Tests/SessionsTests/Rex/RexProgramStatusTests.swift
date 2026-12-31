import XCTest
@testable import Sessions

/// Port of flutter_test/rex_status_test.dart (4) on the shared pipeline
/// fixture, plus route decoding.
final class RexProgramStatusTests: XCTestCase {
    static let fixture = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("fixtures/pipeline/rex-status-claude-and-build.json")

    static func blockedPush() throws -> [String: Any] {
        let data = try Data(contentsOf: fixture)
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for case let step as [String: Any] in root["steps"] as? [Any] ?? [] {
            for case let push as [String: Any] in step["pushes"] as? [Any] ?? [] {
                let details = push["details"] as? [String: Any]
                if details?["agent"] as? String == "rex",
                   details?["category"] as? String == "approval_required" {
                    return push
                }
            }
        }
        throw XCTSkip("fixture has no Rex blocked status")
    }

    static func blocked(program: Bool = true) throws -> RexProgramStatus {
        let push = try blockedPush()
        var details = try XCTUnwrap(push["details"] as? [String: Any])
        if !program { details["project"] = nil }
        return try XCTUnwrap(RexProgramStatus(status: push["status"] as? String ?? "", details: details))
    }

    func testARexStatusThatNeedsYouIsARexRowOnItsBlock() throws {
        let push = try Self.blockedPush()
        let route = try XCTUnwrap((push["details"] as? [String: Any])?["route"] as? [String: Any])
        let status = try Self.blocked()
        XCTAssertTrue(status.needsYou)
        XCTAssertEqual(status.pane.block, route["window"] as? String)
        XCTAssertEqual(status.pane.block, "block:01a21768-b16c-78d1-a48c-82fbd15db25d")
        XCTAssertEqual(status.pane.sessionId, "session:01a21754-37a7-754f-8ab2-7e336da4a309")
        XCTAssertEqual(status.pane.instanceId, "c3eb79e4-a357-407e-8d31-522a272eb27e")
        XCTAssertEqual(status.pane.remoteSessionTarget.manager, .rex)
        XCTAssertEqual(status.event, push["eventId"] as? String)
    }

    func testAnAnswerAttributedToARexStatusIsNeverTyped() throws {
        XCTAssertFalse(RexProgramStatus.acceptsAnswer(agent: "rex"))
        XCTAssertFalse(try Self.blocked().acceptsAnswer)
        let asked = try XCTUnwrap(RexProgramStatus(status: "attention", details: [
            "category": "question", "agent": "rex", "title": "Continue?", "body": "1. Yes\n2. No",
            "route": ["multiplexer": "rex", "route": "event", "window": RexExample.block],
        ]))
        XCTAssertTrue(asked.needsYou)
        XCTAssertFalse(asked.acceptsAnswer)
        XCTAssertTrue(RexProgramStatus.acceptsAnswer(agent: "claude"))
    }

    func testARexStatusIsNamedByTheProgramRexReportsNotAsAnAgent() throws {
        let status = try Self.blocked()
        XCTAssertEqual(status.title, "cargo")
        XCTAssertEqual(status.headline, "cargo needs you")
    }

    func testARexStatusWithNoProgramNameSaysAProgramInRex() throws {
        XCTAssertEqual(try Self.blocked(program: false).headline, "A program in Rex needs you")
        XCTAssertEqual(RexProgramStatus.subject(program: "   "), "A program in Rex")
    }

    func testATrimmedLiveActivityRouteNamesOnlyTheBlock() throws {
        let pane = try XCTUnwrap(RexProgramStatus.pane(route: [
            "multiplexer": "rex", "route": "event", "window": RexExample.block,
        ]))
        XCTAssertEqual(pane.block, RexExample.block)
        XCTAssertNil(pane.sessionId)
        XCTAssertNil(pane.instanceId)
    }

    func testARouteWhoseIdentityDisagreesWithItsWindowIsRefused() {
        let base: [String: Any] = ["multiplexer": "rex", "route": "event", "window": RexExample.block]
        XCTAssertNil(RexProgramStatus.pane(route: base.merging(["rex": [
            "block": "block:01a21798-2271-7b4a-b43e-54c8ae618a00",
            "instance": RexExample.instance, "session": RexExample.session,
        ]]) { $1 }))
        XCTAssertNil(RexProgramStatus.pane(route: base.merging(["rex": [
            "block": RexExample.block, "instance": "not-a-uuid", "session": RexExample.session,
        ]]) { $1 }))
        XCTAssertNil(RexProgramStatus.pane(route: base.merging(["window": "t7"]) { $1 }))
        XCTAssertNil(RexProgramStatus.pane(route: base.merging(["multiplexer": "tmux"]) { $1 }))
        XCTAssertNil(RexProgramStatus.pane(route: base.merging(["route": "bad event!"]) { $1 }))
    }
}
