import XCTest
@testable import Sessions

final class RexCreateTests: XCTestCase {
    private final class Server: @unchecked Sendable {
        let lock = NSLock()
        var sessions: [String: [String: Any]] = [:]
        var failCreate: String?
        var sent = 0
    }

    private static let created = "session:01a21798-2270-7290-9f15-0b946b4197ff"
    private static let createdBlock = "block:01a21798-2271-7b4a-b43e-54c8ae6180ff"
    private static let request = RexCreateRequest(name: "build", operationId: "op-1", directory: "/srv/example")

    private func fake(_ server: Server) -> RexFakeControl {
        RexFakeControl { _, method, payload in
            server.lock.withLock {
                switch method {
                case "session.list":
                    return .payload(["sessions": server.sessions.map { id, view in
                        ["session_id": id, "label": view["label"] ?? NSNull()]
                    }])
                case "session.attach":
                    guard let view = server.sessions[payload["session_id"] as? String ?? ""] else {
                        return .error("session_not_found")
                    }
                    return .payload(["view": view])
                case "session.create":
                    if let code = server.failCreate { return .error(code) }
                    let windows = payload["initial_windows"] as? [[String: Any]] ?? []
                    server.sessions[Self.created] = RexExample.view(
                        Self.created, label: payload["label"] as? String,
                        windowLabel: windows.first?["window_label"] as? String ?? "",
                        blocks: [Self.createdBlock])
                    return .payload(["session_id": Self.created])
                default:
                    return .error("not_found")
                }
            }
        }
    }

    func testCreateSendsOneSessionWithItsOperationMarkerAndDirectory() async throws {
        let server = Server()
        let fake = fake(server)
        let control = try await fake.connect()
        let target = try await RexProvider.create(Self.request, control: control, server: RexExample.server,
                                                  markSent: { server.lock.withLock { server.sent += 1 } })
        XCTAssertEqual(target.block, Self.createdBlock)
        XCTAssertEqual(target.sessionId, Self.created)
        XCTAssertEqual(server.sent, 1)
        let sent = try XCTUnwrap(fake.payloads("session.create").first)
        XCTAssertEqual(sent["label"] as? String, "build")
        let window = try XCTUnwrap((sent["initial_windows"] as? [[String: Any]])?.first)
        XCTAssertEqual(window["window_label"] as? String, "shinphony.operation:op-1")
        let block = ((window["layout"] as? [String: Any])?["block"] as? [String: Any])
        XCTAssertEqual(block?["flavor"] as? String, "com.superlogical.terminal.shell")
        XCTAssertEqual((block?["options"] as? [String: Any])?["cwd"] as? String, "/srv/example")
        await control.close()
    }

    func testARetriedCreateFindsTheSameOperationAndSendsNothing() async throws {
        let server = Server()
        server.sessions[Self.created] = RexExample.view(Self.created, label: "build",
                                                        windowLabel: "shinphony.operation:op-1",
                                                        blocks: [Self.createdBlock])
        let fake = fake(server)
        let control = try await fake.connect()
        let target = try await RexProvider.create(Self.request, control: control, server: RexExample.server,
                                                  markSent: { server.lock.withLock { server.sent += 1 } })
        XCTAssertEqual(target.block, Self.createdBlock)
        XCTAssertEqual(server.sent, 0)
        XCTAssertFalse(fake.methods().contains("session.create"))
        await control.close()
    }

    func testTwoSessionsForOneOperationAreUncertain() async throws {
        let server = Server()
        for suffix in ["a1", "a2"] {
            let id = "session:01a21798-2270-7290-9f15-0b946b4197" + suffix
            server.sessions[id] = RexExample.view(id, label: "build", windowLabel: "shinphony.operation:op-1",
                                                  blocks: ["block:01a21798-2271-7b4a-b43e-54c8ae6180" + suffix])
        }
        let control = try await fake(server).connect()
        do {
            _ = try await RexProvider.create(Self.request, control: control, server: RexExample.server,
                                             markSent: {})
            XCTFail("expected an uncertain failure")
        } catch let failure as RexCreateFailure {
            XCTAssertTrue(failure.uncertain)
            XCTAssertEqual(failure.message,
                           "More than one target matches this operation. Select it in Remote sessions.")
        }
        await control.close()
    }

    func testAFailedReplyAfterSendingSaysRetryVerifiesTheSameOperation() async throws {
        let server = Server()
        server.failCreate = "internal"
        let control = try await fake(server).connect()
        do {
            _ = try await RexProvider.create(Self.request, control: control, server: RexExample.server,
                                             markSent: {})
            XCTFail("expected an uncertain failure")
        } catch let failure as RexCreateFailure {
            XCTAssertTrue(failure.uncertain)
            XCTAssertEqual(failure.message,
                           "The server reply was lost or invalid. Retry verifies this same operation before creating anything.")
        }
        await control.close()
    }
}
