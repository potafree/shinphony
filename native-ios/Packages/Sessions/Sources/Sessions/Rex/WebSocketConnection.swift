import Foundation

/// A client WebSocket over one `RexByteStream`: RFC 6455 framing with no
/// extensions. Frames are written in order by one writer task; pings are
/// answered; a peer close is echoed; a protocol error closes with its code.
public final class WebSocketConnection: @unchecked Sendable {
    public let subprotocol: String?
    public let messages: AsyncThrowingStream<WebSocketMessage, Error>
    public var closeCode: UInt16? { lock.withLock { receivedCloseCode } }

    private let transport: RexByteStream
    private let messageSink: AsyncThrowingStream<WebSocketMessage, Error>.Continuation
    private let outgoing: AsyncStream<Data>.Continuation
    private let lock = NSLock()
    private let peerClosed = RexPromise<Void>()
    private var closeSent = false
    private var finished = false
    private var receivedCloseCode: UInt16?
    private var paused = false
    private var resumeWaiter: CheckedContinuation<Void, Never>?

    public static func connect(
        over transport: RexByteStream,
        host: String = "localhost",
        path: String,
        protocols: [String],
        maxMessageBytes: Int,
        timeout: TimeInterval = 8
    ) async throws -> WebSocketConnection {
        let handshake = WebSocketHandshake(host: host, path: path, protocols: protocols)
        do {
            try await transport.write(handshake.request)
            let opened = try await withRexDeadline(timeout, timeoutError: WebSocketError.timeout) {
                var iterator = transport.incoming.makeAsyncIterator()
                var buffer = Data()
                while true {
                    guard let chunk = try await iterator.next() else {
                        throw WebSocketError.handshake("closed before the response")
                    }
                    buffer.append(chunk)
                    if let split = try WebSocketHandshake.splitHead(buffer) {
                        return OpenedStream(head: split.head, rest: split.rest, iterator: iterator)
                    }
                }
            }
            let chosen = try handshake.validate(responseHead: opened.head)
            let connection = WebSocketConnection(transport: transport, subprotocol: chosen)
            connection.startReading(opened.iterator, leftover: opened.rest, maxMessageBytes: maxMessageBytes)
            return connection
        } catch {
            await transport.close()
            throw error
        }
    }

    private struct OpenedStream: @unchecked Sendable {
        let head: String
        let rest: Data
        let iterator: AsyncThrowingStream<Data, Error>.AsyncIterator
    }

    private init(transport: RexByteStream, subprotocol: String?) {
        self.transport = transport
        self.subprotocol = subprotocol
        var sink: AsyncThrowingStream<WebSocketMessage, Error>.Continuation!
        messages = AsyncThrowingStream { sink = $0 }
        messageSink = sink
        var queue: AsyncStream<Data>.Continuation!
        let frames = AsyncStream<Data> { queue = $0 }
        outgoing = queue
        Task { [transport, weak self] in
            for await frame in frames {
                do {
                    try await transport.write(frame)
                } catch {
                    self?.fail(.closed(code: nil), sendClose: false)
                    break
                }
            }
            await transport.close()
        }
    }

    public func send(_ message: WebSocketMessage) throws {
        let frame: Data
        switch message {
        case .text(let text):
            frame = WebSocketFrameEncoder.encode(.text, payload: Data(text.utf8), mask: WebSocketFrameEncoder.randomMask())
        case .binary(let data):
            frame = WebSocketFrameEncoder.encode(.binary, payload: data, mask: WebSocketFrameEncoder.randomMask())
        }
        try lock.withLock {
            guard !closeSent else { throw WebSocketError.closed(code: receivedCloseCode) }
            outgoing.yield(frame)
        }
    }

    /// Stops reading from the stream until `resume()`; bytes stay with the
    /// transport (flow control is the transport's).
    public func pause() {
        lock.withLock { paused = true }
    }

    public func resume() {
        let waiter: CheckedContinuation<Void, Never>? = lock.withLock {
            paused = false
            defer { resumeWaiter = nil }
            return resumeWaiter
        }
        waiter?.resume()
    }

    /// Sends a close frame, waits up to `timeout` for the peer's close or
    /// end of stream, then releases the stream.
    public func close(code: UInt16 = 1000, timeout: TimeInterval = 1) async {
        queueClose(code)
        resume()
        try? await withRexDeadline(timeout, timeoutError: WebSocketError.timeout) { [peerClosed] in
            try await peerClosed.value()
        }
        shutdown(error: nil)
    }

    private func queueClose(_ code: UInt16) {
        lock.withLock {
            guard !closeSent else { return }
            closeSent = true
            outgoing.yield(WebSocketFrameEncoder.encode(.close, payload: WebSocketFrameEncoder.closePayload(code: code),
                                                        mask: WebSocketFrameEncoder.randomMask()))
        }
    }

    private func startReading(_ iterator: AsyncThrowingStream<Data, Error>.AsyncIterator, leftover: Data,
                              maxMessageBytes: Int) {
        let box = OpenedStream(head: "", rest: leftover, iterator: iterator)
        Task { [self] in
            var iterator = box.iterator
            var parser = WebSocketFrameParser(role: .client, maxPayload: maxMessageBytes)
            var assembler = WebSocketMessageAssembler(maxMessageBytes: maxMessageBytes)
            do {
                if try handle(box.rest, &parser, &assembler) { return }
                while let chunk = try await iterator.next() {
                    await waitWhilePaused()
                    if try handle(chunk, &parser, &assembler) { return }
                }
                peerClosed.succeed(())
                shutdown(error: lock.withLock { closeSent } ? nil : WebSocketError.closed(code: nil))
            } catch let error as WebSocketError {
                fail(error, sendClose: true)
            } catch {
                peerClosed.succeed(())
                shutdown(error: error)
            }
        }
    }

    /// Returns true once the peer's close frame has been handled.
    private func handle(_ data: Data, _ parser: inout WebSocketFrameParser,
                        _ assembler: inout WebSocketMessageAssembler) throws -> Bool {
        guard !data.isEmpty else { return false }
        for frame in try parser.push(data) {
            guard let event = try assembler.accept(frame) else { continue }
            switch event {
            case .message(let message):
                messageSink.yield(message)
            case .ping(let payload):
                lock.withLock {
                    guard !closeSent else { return }
                    outgoing.yield(WebSocketFrameEncoder.encode(.pong, payload: payload,
                                                                mask: WebSocketFrameEncoder.randomMask()))
                }
            case .pong:
                break
            case .close(let code, _):
                lock.withLock { receivedCloseCode = code }
                queueClose(code ?? 1000)
                peerClosed.succeed(())
                shutdown(error: nil)
                return true
            }
        }
        return false
    }

    private func waitWhilePaused() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if paused && !finished {
                resumeWaiter = continuation
                lock.unlock()
            } else {
                lock.unlock()
                continuation.resume()
            }
        }
    }

    private func fail(_ error: WebSocketError, sendClose: Bool) {
        if sendClose { queueClose(error.closeCode) }
        peerClosed.succeed(())
        shutdown(error: error)
    }

    private func shutdown(error: Error?) {
        let waiter: CheckedContinuation<Void, Never>? = lock.withLock {
            guard !finished else { return nil }
            finished = true
            closeSent = true
            outgoing.finish()
            if let error {
                messageSink.finish(throwing: error)
            } else {
                messageSink.finish()
            }
            defer { resumeWaiter = nil }
            return resumeWaiter
        }
        waiter?.resume()
    }
}
