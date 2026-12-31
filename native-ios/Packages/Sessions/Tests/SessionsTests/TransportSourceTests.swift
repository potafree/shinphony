import Foundation
import XCTest
@testable import Sessions

final class FakeTransport: TerminalTransport {
    var onReceive: ((Data) -> Void)?
    var onStderrReceive: ((Data) -> Void)?
    var onClose: ((TransportClose) -> Void)?
    private(set) var sent: [Data] = []
    private(set) var closed = false
    private(set) var resizes: [(Int, Int)] = []

    func send(_ data: Data) { sent.append(data) }
    func close() { closed = true }
    func resize(columns: Int, rows: Int) { resizes.append((columns, rows)) }

    func feed(_ text: String) { onReceive?(Data(text.utf8)) }
    func feedStderr(_ text: String) { onStderrReceive?(Data(text.utf8)) }
    func end() { onClose?(.ended(exitCode: nil)) }
}

final class TransportSourceTests: XCTestCase {
    // SP-07: PTY source forwards bytes both ways and resize to the transport.
    func testPTYSourceForwardsBytesAndResize() {
        let transport = FakeTransport()
        let source = PTYSource(transport: transport)
        var received: [Data] = []
        source.onOutput = { received.append($0) }
        source.start()
        XCTAssertEqual(source.state, .running)
        transport.feed("hello")
        XCTAssertEqual(received, [Data("hello".utf8)])
        source.send(Data("keys".utf8))
        XCTAssertEqual(transport.sent, [Data("keys".utf8)])
        source.resize(columns: 132, rows: 43)
        XCTAssertEqual(transport.resizes.first?.0, 132)
        XCTAssertEqual(transport.resizes.first?.1, 43)
        transport.end()
        XCTAssertEqual(source.state, .disconnected)
    }

    func testPTYSourceStopClosesTransport() {
        let transport = FakeTransport()
        let source = PTYSource(transport: transport)
        source.start()
        source.stop()
        XCTAssertTrue(transport.closed)
        XCTAssertEqual(source.state, .stopped)
    }

    // SP-07 criterion: detach marker on a scripted fake channel makes the
    // source state "detached", not "disconnected" — even after the channel ends.
    func testHcAttachSourceBecomesDetachedOnMarker() {
        let transport = FakeTransport()
        let marker = "\u{1b}]9;shinphony-hc-detached=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\u{07}"
        let source = HcAttachSource(transport: transport, detachMarker: marker)
        source.start()
        transport.feed("screen bytes")
        XCTAssertEqual(source.state, .running)
        transport.feed("tail \(marker)")  // marker split across chunks below too
        XCTAssertEqual(source.state, .detached)
        transport.end()
        XCTAssertEqual(source.state, .detached)
    }

    func testHcAttachSourceMarkerSplitAcrossChunks() {
        let transport = FakeTransport()
        let marker = "\u{1b}]9;shinphony-hc-detached=BBBBBBBBBBBBBBBBBBBBBBBBBBBBBBBB\u{07}"
        let source = HcAttachSource(transport: transport, detachMarker: marker)
        source.start()
        let split = marker.index(marker.startIndex, offsetBy: 12)
        transport.feed(String(marker[..<split]))
        XCTAssertEqual(source.state, .running)
        transport.feed(String(marker[split...]))
        XCTAssertEqual(source.state, .detached)
    }

    func testHcAttachSourceWithoutMarkerBecomesDisconnectedOnEnd() {
        let transport = FakeTransport()
        let source = HcAttachSource(
            transport: transport, detachMarker: "\u{1b}]9;shinphony-hc-detached=X\u{07}")
        source.start()
        transport.feed("still attached")
        transport.end()
        XCTAssertEqual(source.state, .disconnected)
    }
}

final class HcLineClientTests: XCTestCase {
    private func helloLine(id: Int = 1) -> String {
        "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"result\":{\"generation\":1,"
            + "\"core\":{\"id\":\"test-core\"},"
            + "\"methods\":[\"terminal.list\",\"terminal.attach\"]}}\n"
    }

    private func listLine(id: Int = 2) -> String {
        "{\"jsonrpc\":\"2.0\",\"id\":\(id),\"result\":{\"terminals\":["
            + "{\"address\":\"t1\",\"name\":null,\"created_ms\":100,"
            + "\"state\":\"live\",\"pid\":100,\"reason\":null}]}}\n"
    }

    func testClientHelloThenListSucceeds() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        // hello request went out first, id 1.
        let sent0 = String(data: transport.sent.first ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(sent0.contains("\"id\":1"), sent0)
        XCTAssertTrue(sent0.contains("\"method\":\"hello\""), sent0)
        transport.feed(helloLine())
        // second request follows the hello reply.
        XCTAssertEqual(transport.sent.count, 2)
        let sent1 = String(data: transport.sent.last ?? Data(), encoding: .utf8) ?? ""
        XCTAssertTrue(sent1.contains("\"id\":2"), sent1)
        XCTAssertTrue(sent1.contains("terminal.list"), sent1)
        transport.feed(listLine())
        let value = try XCTUnwrap(captured)
        let resolved = try value.get()
        let targets = try HcProvider.parseSnapshot(
            resolved.hello, resolved.result, windows: false)
        XCTAssertEqual(targets.map(\.name), ["t1"])
    }

    // SP-07 criterion: a reply line over the 2 MiB cap is rejected, not buffered forever.
    func testClientRejectsLineOverTwoMiB() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        let big = String(repeating: "a", count: 2 * 1024 * 1024 + 1)
        transport.feed(big + "\n")
        let error = try XCTUnwrap(captured).error
        XCTAssertEqual(error, .responseTooLarge)
    }

    // SP-07 criterion: invalid JSON on the line fails the request.
    func testClientRejectsInvalidJSON() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        transport.feed("this is not json\n")
        XCTAssertEqual(try XCTUnwrap(captured).error, .invalidJSON)
    }

    // SP-07 criterion: out-of-order replies (id 2 before the hello id 1) fail closed.
    func testClientRejectsOutOfOrderReply() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        transport.feed(listLine(id: 2))
        XCTAssertEqual(try XCTUnwrap(captured).error, .unexpectedID(2))
    }

    func testClientRejectsUnknownAndDuplicateIDs() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        transport.feed(helloLine(id: 99))
        XCTAssertEqual(try XCTUnwrap(captured).error, .unexpectedID(99))

        let transport2 = FakeTransport()
        let client2 = HcLineClient(transport: transport2)
        var captured2: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client2.fetchSnapshot(method: "terminal.list", params: [:]) { captured2 = $0 }
        transport2.feed(helloLine())
        transport2.feed(helloLine())  // duplicate id 1
        XCTAssertEqual(try XCTUnwrap(captured2).error, .unexpectedID(1))
    }

    func testClientSurfacesRemoteErrorMessage() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        transport.feed(helloLine())
        transport.feed(
            "{\"jsonrpc\":\"2.0\",\"id\":2,\"error\":{\"message\":\"boom\\ninside\"}}\n")
        let error = try XCTUnwrap(captured).error
        guard case let .remote(failure) = error else {
            return XCTFail("expected .remote, got \(String(describing: error))")
        }
        XCTAssertEqual(failure.kind, .unavailable)
        XCTAssertTrue(failure.message.contains("boom inside"), failure.message)
        XCTAssertTrue(failure.message.contains("hc server restart"), failure.message)
    }

    func testClientTruncatedOnEOF() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        transport.feed(helloLine())
        transport.end()
        XCTAssertEqual(try XCTUnwrap(captured).error, .truncated)
    }

    func testClientRejectsOversizedDiagnostics() throws {
        let transport = FakeTransport()
        let client = HcLineClient(transport: transport)
        var captured: Result<(hello: [String: Any], result: [String: Any]), HcRPCError>?
        client.fetchSnapshot(method: "terminal.list", params: [:]) { captured = $0 }
        transport.feedStderr(String(repeating: "x", count: 8193))
        XCTAssertEqual(try XCTUnwrap(captured).error, .diagnosticsTooLarge)
    }
}

extension Result {
    var error: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
