import Foundation
import XCTest
@testable import Sessions

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

final class RexControlTests: XCTestCase {
    private func connected(callTimeout: TimeInterval = 8) async throws -> (RexControl, FakeWebSocketPeer) {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        async let control = RexControl.connect(over: client, callTimeout: callTimeout)
        try await peer.acceptHandshake(protocol: RexControl.subprotocol)
        _ = try await peer.nextText()
        try await peer.sendJSON(["type": "welcome", "protocol": "rex.control.v1", "api_revision": 24])
        return (try await control, peer)
    }

    func testResponsesAreMatchedByIdAndEventsAreIgnored() async throws {
        let (control, peer) = try await connected()
        async let result = control.call("session.list")
        let request = try await peer.nextText()
        XCTAssertEqual(request["type"] as? String, "request")
        XCTAssertEqual(request["method"] as? String, "session.list")
        try await peer.sendJSON(["type": "event", "id": request["id"]!, "payload": ["sessions": ["wrong"]]])
        try await peer.sendJSON(["type": "response", "id": "999", "payload": [:]])
        try await peer.sendJSON(["type": "response", "id": request["id"]!, "payload": ["sessions": []]])
        let payload = try await result
        XCTAssertEqual((payload["sessions"] as? [Any])?.count, 0)
        await control.close()
    }

    func testAnErrorResponseCarriesRexsCodeOnly() async throws {
        let (control, peer) = try await connected()
        async let result = control.call("session.attach", ["session_id": "session:x"])
        let request = try await peer.nextText()
        try await peer.sendJSON(["type": "response", "id": request["id"]!,
                                 "error": ["code": "session_not_found", "message": "secret detail"]])
        do {
            _ = try await result
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("session_not_found"))
            XCTAssertFalse("\(error)".contains("secret"))
        }
        await control.close()
    }

    func testAControlMessageOver2MiBIsRefusedAndClosesWith1009() async throws {
        let (control, peer) = try await connected()
        async let result = control.call("session.view")
        let request = try await peer.nextText()
        let filler = String(repeating: "x", count: RexControl.maxMessageBytes)
        try await peer.sendText("{\"type\":\"response\",\"id\":\"\(request["id"] as! String)\",\"payload\":{\"f\":\"\(filler)\"}}")
        do {
            _ = try await result
            XCTFail("expected invalid_response")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("invalid_response"))
        }
        let close = try await peer.nextEvent()
        XCTAssertEqual(close, .close(code: 1009, reason: ""))
        XCTAssertTrue(control.isClosed)
        await control.waitUntilDone()
    }

    func testAMessageOfExactly2MiBIsAccepted() async throws {
        let (control, peer) = try await connected()
        async let result = control.call("session.view")
        let request = try await peer.nextText()
        let prefix = "{\"type\":\"response\",\"id\":\"\(request["id"] as! String)\",\"payload\":{\"f\":\""
        let suffix = "\"}}"
        let filler = String(repeating: "y", count: RexControl.maxMessageBytes - prefix.utf8.count - suffix.utf8.count)
        try await peer.sendText(prefix + filler + suffix)
        let payload = try await result
        XCTAssertEqual((payload["f"] as? String)?.utf8.count, filler.utf8.count)
        await control.close()
    }

    func testAtMost32CallsArePending() async throws {
        let (control, peer) = try await connected(callTimeout: 2)
        var calls: [Task<[String: Any], Error>] = []
        for _ in 0..<RexControl.maxPending {
            calls.append(Task { try await control.call("server.version") })
        }
        for _ in 0..<RexControl.maxPending { _ = try await peer.nextText() }
        do {
            _ = try await control.call("server.version")
            XCTFail("expected unavailable")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("unavailable"))
        }
        await control.close()
        for call in calls {
            let result = await call.result
            XCTAssertThrowsError(try result.get())
        }
    }

    func testAnUnansweredCallTimesOut() async throws {
        try perfBudgetGate()
        let (control, peer) = try await connected(callTimeout: 0.2)
        let started = Date()
        do {
            _ = try await control.call("server.version")
            XCTFail("expected timeout")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("timeout"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        _ = try await peer.nextText()
        await control.close()
    }

    func testServerCloseEndsPendingCallsAsDisconnected() async throws {
        let (control, peer) = try await connected()
        async let result = control.call("server.version")
        _ = try await peer.nextText()
        try await peer.sendClose(1001)
        do {
            _ = try await result
            XCTFail("expected disconnected")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("disconnected"))
        }
        await control.waitUntilDone()
        XCTAssertTrue(control.isClosed)
    }
}

final class RexDataStreamTests: XCTestCase {
    static let ticket = Data((1...16).map { UInt8($0) }).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")

    static func welcome(nonce: UInt64) -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        bytes[0] = 0x81
        for i in 0..<8 { bytes[24 + i] = UInt8((nonce >> (8 * UInt64(i))) & 0xff) }
        return Data(bytes)
    }

    private func open(welcome: Data) async throws -> (Task<RexDataStream, Error>, FakeWebSocketPeer) {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        let stream = Task { try await RexDataStream.open(over: client, ticket: Self.ticket) }
        try await peer.acceptHandshake(protocol: RexDataStream.subprotocol)
        let first = try await peer.nextEvent()
        XCTAssertEqual(first, .message(.binary(Data([1]) + Data((1...16).map { UInt8($0) }))))
        try await peer.sendBinary(welcome)
        return (stream, peer)
    }

    func testTicketWelcomeNonceAndBytes() async throws {
        let (opening, peer) = try await open(welcome: Self.welcome(nonce: UInt64.max))
        let stream = try await opening.value
        XCTAssertEqual(stream.nonceString, "18446744073709551615")
        try await peer.sendBinary(Data("abc".utf8))
        var bytes = stream.bytes.makeAsyncIterator()
        let chunk = try await bytes.next()
        XCTAssertEqual(chunk, Data("abc".utf8))
        await stream.close()
    }

    func testAMalformedWelcomeIsRejected() async throws {
        var bad = Self.welcome(nonce: 7)
        bad[18] = 1
        let (opening, _) = try await open(welcome: bad)
        do {
            _ = try await opening.value
            XCTFail("expected data_rejected")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("data_rejected"))
        }
    }

    func testAZeroNonceIsRejected() async throws {
        let (opening, _) = try await open(welcome: Self.welcome(nonce: 0))
        do {
            _ = try await opening.value
            XCTFail("expected invalid_nonce")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("invalid_nonce"))
        }
    }

    func testAChunkOver64KiBIsInvalidData() async throws {
        let (opening, peer) = try await open(welcome: Self.welcome(nonce: 9))
        let stream = try await opening.value
        try await peer.sendBinary(Data(count: RexDataStream.maxChunkBytes + 1))
        do {
            for try await _ in stream.bytes {}
            XCTFail("expected invalid_data")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("invalid_data"))
        }
    }

    func testATicketThatIsNot16BytesIsRefusedBeforeConnecting() async throws {
        let (client, _) = PipeEnd.pair()
        do {
            _ = try await RexDataStream.open(over: client, ticket: "c2hvcnQ")
            XCTFail("expected invalid_ticket")
        } catch {
            XCTAssertEqual(error as? RexFailure, RexFailure("invalid_ticket"))
        }
        XCTAssertTrue(client.isClosed)
    }
}
