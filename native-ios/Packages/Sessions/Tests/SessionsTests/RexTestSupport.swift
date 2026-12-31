import Foundation
import XCTest
@testable import Sessions

final class PipeEnd: RexByteStream, @unchecked Sendable {
    let incoming: AsyncThrowingStream<Data, Error>
    private let sink: AsyncThrowingStream<Data, Error>.Continuation
    private let lock = NSLock()
    private weak var peer: PipeEnd?
    private var closed = false
    private(set) var closeCount = 0

    var isClosed: Bool { lock.withLock { closed } }

    private init() {
        var sink: AsyncThrowingStream<Data, Error>.Continuation!
        incoming = AsyncThrowingStream { sink = $0 }
        self.sink = sink
    }

    static func pair() -> (client: PipeEnd, server: PipeEnd) {
        let a = PipeEnd(), b = PipeEnd()
        a.peer = b
        b.peer = a
        return (a, b)
    }

    func write(_ data: Data) async throws {
        guard !isClosed, let peer else { throw WebSocketError.closed(code: nil) }
        peer.receive(data)
    }

    private func receive(_ data: Data) {
        guard !isClosed else { return }
        sink.yield(data)
    }

    func close() async {
        lock.withLock {
            closed = true
            closeCount += 1
        }
        sink.finish()
        peer?.endOfStream()
    }

    private func endOfStream() {
        sink.finish()
    }
}

/// Server side of a WebSocket for tests: answers the opening handshake,
/// parses masked client frames and writes unmasked frames.
final class FakeWebSocketPeer: @unchecked Sendable {
    let end: PipeEnd
    private(set) var requestHead = ""
    private var iterator: AsyncThrowingStream<Data, Error>.AsyncIterator
    private var parser = WebSocketFrameParser(role: .server, maxPayload: 8 << 20)
    private var assembler = WebSocketMessageAssembler(maxMessageBytes: 8 << 20)
    private var pending: [WebSocketEvent] = []

    init(_ end: PipeEnd) {
        self.end = end
        iterator = end.incoming.makeAsyncIterator()
    }

    func acceptHandshake(protocol chosen: String?, extraHeaders: [String] = [], accept: String? = nil,
                         trailing: Data = Data()) async throws {
        var buffer = Data()
        while true {
            guard let chunk = try await iterator.next() else { throw WebSocketError.handshake("eof") }
            buffer.append(chunk)
            if let split = try WebSocketHandshake.splitHead(buffer) {
                requestHead = split.head
                break
            }
        }
        let key = requestHead.components(separatedBy: "\r\n")
            .first { $0.lowercased().hasPrefix("sec-websocket-key:") }
            .map { String($0.dropFirst("sec-websocket-key:".count)).trimmingCharacters(in: .whitespaces) } ?? ""
        var lines = ["HTTP/1.1 101 Switching Protocols", "Upgrade: websocket", "Connection: Upgrade",
                     "Sec-WebSocket-Accept: \(accept ?? WebSocketHandshake.acceptValue(for: key))"]
        if let chosen { lines.append("Sec-WebSocket-Protocol: \(chosen)") }
        lines += extraHeaders
        try await end.write(Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + trailing)
    }

    func nextEvent() async throws -> WebSocketEvent? {
        while pending.isEmpty {
            guard let chunk = try await iterator.next() else { return nil }
            for frame in try parser.push(chunk) {
                if let event = try assembler.accept(frame) { pending.append(event) }
            }
        }
        return pending.removeFirst()
    }

    func nextText() async throws -> [String: Any] {
        guard case .message(.text(let text)) = try await nextEvent() else {
            throw WebSocketError.protocolViolation("expected text")
        }
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
    }

    func send(_ opcode: WebSocketOpcode, _ payload: Data, fin: Bool = true) async throws {
        try await end.write(WebSocketFrameEncoder.encode(opcode, payload: payload, fin: fin, mask: nil))
    }

    func sendText(_ text: String) async throws { try await send(.text, Data(text.utf8)) }

    func sendJSON(_ object: [String: Any]) async throws {
        try await sendText(String(decoding: try JSONSerialization.data(withJSONObject: object), as: UTF8.self))
    }

    func sendBinary(_ data: Data) async throws { try await send(.binary, data) }

    func sendClose(_ code: UInt16) async throws {
        try await send(.close, WebSocketFrameEncoder.closePayload(code: code))
    }
}

func eventually(timeout: TimeInterval = 2, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if condition() { return true }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return condition()
}
