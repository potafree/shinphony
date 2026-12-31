import Foundation
import XCTest
@testable import Sessions

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

final class WebSocketConnectionTests: XCTestCase {
    private func open(protocol chosen: String? = "rex.control.v1", maxMessageBytes: Int = 1 << 20,
                      trailing: Data = Data()) async throws -> (WebSocketConnection, FakeWebSocketPeer) {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        async let accepted: Void = peer.acceptHandshake(protocol: chosen, trailing: trailing)
        let connection = try await WebSocketConnection.connect(over: client, path: "/api/control",
                                                               protocols: ["rex.control.v1"],
                                                               maxMessageBytes: maxMessageBytes, timeout: 2)
        try await accepted
        return (connection, peer)
    }

    func testTextRoundTripsAndClientFramesAreMasked() async throws {
        let (connection, peer) = try await open()
        XCTAssertEqual(connection.subprotocol, "rex.control.v1")
        XCTAssertTrue(peer.requestHead.hasPrefix("GET /api/control HTTP/1.1"))
        try connection.send(.text("hello"))
        let got1 = try await peer.nextEvent()
        XCTAssertEqual(got1, .message(.text("hello")))
        try await peer.sendText("world")
        var messages = connection.messages.makeAsyncIterator()
        let got2 = try await messages.next()
        XCTAssertEqual(got2, .text("world"))
    }

    func testFrameBytesInTheHandshakeChunkAreDelivered() async throws {
        let first = WebSocketFrameEncoder.encode(.binary, payload: Data([1, 2, 3]), mask: nil)
        let (connection, _) = try await open(trailing: first)
        var messages = connection.messages.makeAsyncIterator()
        let got3 = try await messages.next()
        XCTAssertEqual(got3, .binary(Data([1, 2, 3])))
    }

    func testPingIsAnsweredWithPongCarryingItsPayload() async throws {
        let (_, peer) = try await open()
        try await peer.send(.ping, Data("beat".utf8))
        let got4 = try await peer.nextEvent()
        XCTAssertEqual(got4, .pong(Data("beat".utf8)))
    }

    func testPeerCloseIsEchoedAndEndsMessagesCleanly() async throws {
        let (connection, peer) = try await open()
        try await peer.sendClose(1001)
        let got5 = try await peer.nextEvent()
        XCTAssertEqual(got5, .close(code: 1001, reason: ""))
        var messages = connection.messages.makeAsyncIterator()
        let end = try await messages.next()
        XCTAssertNil(end)
        XCTAssertEqual(connection.closeCode, 1001)
        XCTAssertThrowsError(try connection.send(.text("late")))
    }

    func testClientCloseSendsNormalClosureAndReleasesTheStream() async throws {
        let (connection, peer) = try await open()
        async let closing: Void = connection.close()
        let got6 = try await peer.nextEvent()
        XCTAssertEqual(got6, .close(code: 1000, reason: ""))
        try await peer.sendClose(1000)
        await closing
        let end = try await peer.nextEvent()
        XCTAssertNil(end)
    }

    func testMaskedServerFrameFailsWith1002() async throws {
        let (connection, peer) = try await open()
        try await peer.end.write(WebSocketFrameEncoder.encode(.text, payload: Data("x".utf8), mask: [1, 2, 3, 4]))
        let got7 = try await peer.nextEvent()
        XCTAssertEqual(got7, .close(code: 1002, reason: ""))
        do {
            for try await _ in connection.messages {}
            XCTFail("expected a protocol error")
        } catch {
            XCTAssertEqual(error as? WebSocketError, .protocolViolation("masked server frame"))
        }
    }

    func testOversizedMessageFailsWith1009() async throws {
        let (connection, peer) = try await open(maxMessageBytes: 16)
        try await peer.sendBinary(Data(repeating: 7, count: 17))
        let got8 = try await peer.nextEvent()
        XCTAssertEqual(got8, .close(code: 1009, reason: ""))
        do {
            for try await _ in connection.messages {}
            XCTFail("expected messageTooBig")
        } catch {
            XCTAssertEqual(error as? WebSocketError, .messageTooBig)
        }
    }

    func testAbruptEndOfStreamIsAnError() async throws {
        let (connection, peer) = try await open()
        await peer.end.close()
        do {
            for try await _ in connection.messages {}
            XCTFail("expected closed")
        } catch {
            XCTAssertEqual(error as? WebSocketError, .closed(code: nil))
        }
    }

    func testSilentServerTimesOutTheHandshakeAndClosesTheStream() async throws {
        try perfBudgetGate()
        let (client, server) = PipeEnd.pair()
        defer { withExtendedLifetime(server) {} }
        let started = Date()
        do {
            _ = try await WebSocketConnection.connect(over: client, path: "/api/data", protocols: ["p"],
                                                      maxMessageBytes: 1024, timeout: 0.2)
            XCTFail("expected timeout")
        } catch {
            XCTAssertEqual(error as? WebSocketError, .timeout)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
        XCTAssertTrue(client.isClosed)
    }

    func testWrongAcceptIsRefusedAndClosesTheStream() async throws {
        let (client, server) = PipeEnd.pair()
        let peer = FakeWebSocketPeer(server)
        async let accepted: Void = peer.acceptHandshake(protocol: "p", accept: "bm90IHRoZSBhY2NlcHQ=")
        do {
            _ = try await WebSocketConnection.connect(over: client, path: "/", protocols: ["p"],
                                                      maxMessageBytes: 1024, timeout: 2)
            XCTFail("expected a handshake failure")
        } catch {
            XCTAssertEqual(error as? WebSocketError, .handshake("accept"))
        }
        try await accepted
        XCTAssertTrue(client.isClosed)
    }

    func testPauseHoldsDeliveryUntilResume() async throws {
        let (connection, peer) = try await open()
        connection.pause()
        try await peer.sendText("one")
        try await peer.sendText("two")
        let box = MessageBox()
        let reader = Task {
            for try await message in connection.messages { box.append(message) }
        }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(box.isEmpty)
        connection.resume()
        let delivered = await eventually { box.count == 2 }
        XCTAssertTrue(delivered)
        reader.cancel()
    }
}

final class MessageBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [WebSocketMessage] = []
    func append(_ message: WebSocketMessage) { lock.withLock { items.append(message) } }
    var count: Int { lock.withLock { items.count } }
    var isEmpty: Bool { count == 0 }
}
