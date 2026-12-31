import XCTest
@testable import Sessions

/// Port of test/rex_reconnect_test.dart (7 cases).
final class RexReconnectTests: XCTestCase {
    static let session = "session:01a2175a-3f61-792f-b654-b049b17763a4"
    static let otherSession = "session:01a2175a-3f61-792f-b654-b049b17763a5"
    static let block = "block:01a2175a-3f61-7b5a-8db9-f85873473502"
    static let otherBlock = "block:01a2175a-3f61-7b5a-8db9-f85873473503"
    static let host = "365d63cc-1209-458d-85fd-be9fe4680ed8"
    static let socket = "/tmp/example/rex.sock"
    static let before = "11111111-1111-4111-8111-111111111111"
    static let after = "22222222-2222-4222-8222-222222222222"

    static func view(_ blocks: [String], session: String = session) -> [String: Any] {
        [
            "session_id": session,
            "label": "example",
            "windows": [[
                "layers": [[
                    "blocks": blocks.map {
                        ["block_id": $0, "label": "shell", "creator_name": "com.superlogical.terminal", "host_id": host]
                    },
                ]],
            ]],
        ]
    }

    static func targets(_ instance: String, _ blocks: [String], session: String = session) throws -> [RexTarget] {
        try RexProvider.targets(view: view(blocks, session: session), socket: socket, instance: instance, host: host)
    }

    func testASavedTerminalIsFoundAgainAfterARexRestart() throws {
        let saved = try XCTUnwrap(try Self.targets(Self.before, [Self.block]).first)
        let found = try RexProvider.reresolve(saved, in: try Self.targets(Self.after, [Self.otherBlock, Self.block]))
        XCTAssertEqual(found.block, Self.block)
        XCTAssertEqual(found.sessionId, Self.session)
        XCTAssertEqual(found.instanceId, Self.after)
        XCTAssertNotEqual(found.identity, saved.identity)
    }

    func testATerminalThatIsNoLongerInTheSessionIsGone() throws {
        let saved = try XCTUnwrap(try Self.targets(Self.before, [Self.block]).first)
        XCTAssertThrowsError(try RexProvider.reresolve(saved, in: try Self.targets(Self.after, [Self.otherBlock]))) {
            XCTAssertEqual(($0 as? RexFailure)?.code, "target_gone")
        }
    }

    func testAGoneTerminalAndAMissingSessionReadTheSameToTheUser() {
        let message = "This Rex terminal is gone. Pick another one from the session list."
        XCTAssertEqual(RexFailure("target_gone").message, message)
        XCTAssertEqual(RexFailure("session_not_found").message, message)
    }

    func testTheSamePaneAfterARexRestartReusesItsTab() throws {
        let saved = try XCTUnwrap(try Self.targets(Self.before, [Self.block]).first)
        let again = try XCTUnwrap(try Self.targets(Self.after, [Self.block]).first)
        XCTAssertTrue(saved.sameTerminal(again))
        XCTAssertFalse(saved.sameTerminal(try XCTUnwrap(try Self.targets(Self.after, [Self.otherBlock]).first)))
    }

    private final class Host: @unchecked Sendable {
        let views: [String: [String: Any]] = [
            RexReconnectTests.otherSession: RexReconnectTests.view([RexReconnectTests.otherBlock],
                                                                    session: RexReconnectTests.otherSession),
            RexReconnectTests.session: RexReconnectTests.view([RexReconnectTests.block]),
        ]
        let order = [RexReconnectTests.otherSession, RexReconnectTests.session]
        var viewed: [String] = []

        func read(_ id: String) throws -> [RexTarget] {
            viewed.append(id)
            guard let view = views[id] else { throw RexFailure("session_not_found") }
            return try RexProvider.targets(view: view, socket: RexReconnectTests.socket,
                                           instance: RexReconnectTests.after, host: RexReconnectTests.host)
        }
    }

    func testARouteThatNamesOnlyItsBlockIsFoundInWhicheverSessionHoldsIt() async throws {
        let host = Host()
        let found = try await RexProvider.locate(block: Self.block, sessions: { host.order }, view: { try host.read($0) })
        XCTAssertEqual(found.sessionId, Self.session)
        XCTAssertEqual(found.instanceId, Self.after)
        XCTAssertEqual(found.socket, Self.socket)
    }

    func testARouteThatNamesOnlyItsBlockIsGoneWhenNoSessionHoldsIt() async throws {
        let host = Host()
        do {
            _ = try await RexProvider.locate(block: "block:01a2175a-3f61-7b5a-8db9-f85873473599",
                                             sessions: { host.order }, view: { try host.read($0) })
            XCTFail("expected target_gone")
        } catch {
            XCTAssertEqual((error as? RexFailure)?.code, "target_gone")
        }
        XCTAssertEqual(host.viewed.count, 2)
    }

    func testASessionThatVanishedWhileLookingIsSkipped() async throws {
        let host = Host()
        let found = try await RexProvider.locate(
            block: Self.block,
            sessions: { ["session:01a2175a-3f61-792f-b654-b049b17763a6"] + host.order },
            view: { try host.read($0) })
        XCTAssertEqual(found.block, Self.block)
    }
}
