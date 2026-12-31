import Foundation

typealias RexJSON = [String: Any]

enum RexJSONCoding {
    static func encode(_ object: RexJSON) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self)
    }

    static func object(_ text: String) -> RexJSON? {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8), options: [.fragmentsAllowed])) as? RexJSON
    }

    static func int(_ value: Any?) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
        let int = number.intValue
        return NSNumber(value: int) == number ? int : nil
    }
}

/// Rex 0.1.0-preview.25 / API revision 24 only: the control WebSocket
/// (`/api/control`, `rex.control.v1`) over one byte stream to the server's
/// Unix socket. No CLI attach, screen polling or server autostart.
public final class RexControl: @unchecked Sendable {
    public static let revision = 24
    public static let minimumVersion = "0.1.0-preview.25"
    public static let maxMessageBytes = 2 * 1024 * 1024
    public static let maxPending = 32
    public static let path = "/api/control"
    public static let subprotocol = "rex.control.v1"

    public static var platformName: String {
        #if os(iOS)
        return "ios"
        #else
        return "macos"
        #endif
    }

    private let socket: WebSocketConnection
    private let callTimeout: TimeInterval
    private let lock = NSLock()
    private let ready = RexPromise<Void>()
    private let finished = RexPromise<Void>()
    private var pending: [String: RexPromise<RexJSON>] = [:]
    private var nextId = 0
    private var closed = false

    public var isClosed: Bool { lock.withLock { closed } }

    private init(socket: WebSocketConnection, callTimeout: TimeInterval) {
        self.socket = socket
        self.callTimeout = callTimeout
    }

    public static func connect(
        over stream: RexByteStream,
        host: String = "localhost",
        connectTimeout: TimeInterval = 8,
        welcomeTimeout: TimeInterval = 5,
        callTimeout: TimeInterval = 8
    ) async throws -> RexControl {
        let socket: WebSocketConnection
        do {
            socket = try await WebSocketConnection.connect(
                over: stream, host: host, path: path, protocols: [subprotocol],
                maxMessageBytes: maxMessageBytes, timeout: connectTimeout)
        } catch let error as WebSocketError {
            throw rexFailure(error, connecting: true)
        }
        let control = RexControl(socket: socket, callTimeout: callTimeout)
        control.startReceiving()
        do {
            try socket.send(.text(RexJSONCoding.encode([
                "type": "hello",
                "api_revision": revision,
                "api_min_revision": revision,
                "client": ["kind": "app", "platform": platformName, "name": "Shinphony"],
            ])))
            try await withRexDeadline(welcomeTimeout, timeoutError: RexFailure("timeout")) { [ready = control.ready] in
                try await ready.value()
            }
            return control
        } catch {
            await control.close()
            throw (error as? WebSocketError).map { rexFailure($0, connecting: true) } ?? error
        }
    }

    static func rexFailure(_ error: WebSocketError, connecting: Bool = false) -> RexFailure {
        switch error {
        case .messageTooBig, .invalidUTF8, .protocolViolation: return RexFailure("invalid_response")
        case .timeout: return RexFailure("timeout")
        case .handshake: return RexFailure(connecting ? "unavailable" : "invalid_response")
        case .closed: return RexFailure("disconnected")
        }
    }

    private func startReceiving() {
        Task { [self] in
            do {
                for try await message in socket.messages {
                    receive(message)
                }
                fail(RexFailure("disconnected"))
            } catch let error as WebSocketError {
                fail(Self.rexFailure(error))
            } catch {
                fail(error)
            }
        }
    }

    private func receive(_ message: WebSocketMessage) {
        do {
            guard case .text(let text) = message, text.utf8.count <= Self.maxMessageBytes,
                  let row = RexJSONCoding.object(text) else {
                throw RexFailure("invalid_response")
            }
            if !ready.isResolved {
                guard row["type"] as? String == "welcome",
                      row["protocol"] as? String == Self.subprotocol,
                      RexJSONCoding.int(row["api_revision"]) == Self.revision else {
                    throw RexFailure("update_required")
                }
                ready.succeed(())
                return
            }
            guard row["type"] as? String == "response", let id = row["id"] as? String else { return }
            guard let request = lock.withLock({ pending.removeValue(forKey: id) }) else { return }
            if let error = row["error"] as? RexJSON {
                request.fail(RexFailure((error["code"] as? String) ?? "request_failed"))
            } else if let payload = row["payload"] as? RexJSON {
                request.succeed(payload)
            } else {
                request.fail(RexFailure("invalid_response"))
            }
        } catch {
            fail(error)
            Task { await close() }
        }
    }

    public func call(_ method: String, _ payload: [String: Any] = [:]) async throws -> [String: Any] {
        let (id, result): (String, RexPromise<RexJSON>) = try lock.withLock {
            guard !closed, pending.count < Self.maxPending else { throw RexFailure("unavailable") }
            nextId += 1
            let id = String(nextId)
            let result = RexPromise<RexJSON>()
            pending[id] = result
            return (id, result)
        }
        defer { _ = lock.withLock { pending.removeValue(forKey: id) } }
        do {
            try socket.send(.text(RexJSONCoding.encode([
                "type": "request", "id": id, "method": method, "payload": payload,
            ])))
        } catch let error as WebSocketError {
            throw Self.rexFailure(error)
        }
        return try await withRexDeadline(callTimeout, timeoutError: RexFailure("timeout")) {
            try await result.value()
        }
    }

    /// Returns once the control connection has ended for any reason.
    public func waitUntilDone() async {
        _ = try? await finished.value()
    }

    private func fail(_ error: Error) {
        let requests: [RexPromise<RexJSON>] = lock.withLock {
            closed = true
            defer { pending.removeAll() }
            return Array(pending.values)
        }
        ready.fail(error)
        for request in requests { request.fail(error) }
        finished.succeed(())
    }

    public func close() async {
        fail(RexFailure("disconnected"))
        await socket.close()
    }
}

/// The terminal data WebSocket (`/api/data`, `rex.data.terminal.v1`):
/// a 16-byte ticket in, a 32-byte welcome carrying the APC nonce, then raw
/// terminal bytes (snapshot envelope first, see `RexTerminalDecoder`).
public final class RexDataStream: @unchecked Sendable {
    public static let path = "/api/data"
    public static let subprotocol = "rex.data.terminal.v1"
    public static let maxChunkBytes = 65536

    public let nonce: UInt64
    public var nonceString: String { String(nonce) }
    public let bytes: AsyncThrowingStream<Data, Error>
    private let socket: WebSocketConnection

    private init(socket: WebSocketConnection, nonce: UInt64, bytes: AsyncThrowingStream<Data, Error>) {
        self.socket = socket
        self.nonce = nonce
        self.bytes = bytes
    }

    public static func ticketBytes(_ ticket: String) throws -> Data {
        var normalized = ticket.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while normalized.count % 4 != 0 { normalized += "=" }
        guard let bytes = Data(base64Encoded: normalized), bytes.count == 16 else {
            throw RexFailure("invalid_ticket")
        }
        return bytes
    }

    /// Parses the server welcome; nil when it is not a valid welcome.
    public static func welcomeNonce(_ data: Data) -> UInt64? {
        let b = [UInt8](data)
        guard b.count == 32, b[0] == 0x81, b[17] == 0, b[18] == 0, b[19] == 0 else { return nil }
        var nonce: UInt64 = 0
        for i in stride(from: 31, through: 24, by: -1) { nonce = nonce << 8 | UInt64(b[i]) }
        return nonce
    }

    public static func open(
        over stream: RexByteStream,
        ticket: String,
        host: String = "localhost",
        connectTimeout: TimeInterval = 8,
        welcomeTimeout: TimeInterval = 5
    ) async throws -> RexDataStream {
        let ticketBytes: Data
        do {
            ticketBytes = try Self.ticketBytes(ticket)
        } catch {
            await stream.close()
            throw error
        }
        let socket: WebSocketConnection
        do {
            socket = try await WebSocketConnection.connect(
                over: stream, host: host, path: path, protocols: [subprotocol],
                maxMessageBytes: maxChunkBytes, timeout: connectTimeout)
        } catch let error as WebSocketError {
            throw RexControl.rexFailure(error, connecting: true)
        }
        let welcome = RexPromise<UInt64>()
        var sink: AsyncThrowingStream<Data, Error>.Continuation!
        let bytes = AsyncThrowingStream<Data, Error> { sink = $0 }
        Task { [sink] in
            func failure(_ error: Error) -> Error {
                switch error {
                case WebSocketError.messageTooBig: return RexFailure("invalid_data")
                case let error as WebSocketError: return RexControl.rexFailure(error)
                default: return error
                }
            }
            do {
                for try await message in socket.messages {
                    guard case .binary(let data) = message else {
                        throw welcome.isResolved ? RexFailure("invalid_data") : RexFailure("data_rejected")
                    }
                    if !welcome.isResolved {
                        guard let nonce = welcomeNonce(data) else { throw RexFailure("data_rejected") }
                        guard nonce != 0 else { throw RexFailure("invalid_nonce") }
                        welcome.succeed(nonce)
                    } else if !data.isEmpty && data.count <= maxChunkBytes {
                        sink!.yield(data)
                    } else {
                        throw RexFailure("invalid_data")
                    }
                }
                welcome.fail(RexFailure("disconnected"))
                sink!.finish()
            } catch {
                let mapped = failure(error)
                welcome.fail(mapped)
                sink!.finish(throwing: mapped)
                await socket.close(code: 1002, timeout: 0.2)
            }
        }
        do {
            try socket.send(.binary(Data([1]) + ticketBytes))
            let nonce = try await withRexDeadline(welcomeTimeout, timeoutError: RexFailure("timeout")) {
                try await welcome.value()
            }
            return RexDataStream(socket: socket, nonce: nonce, bytes: bytes)
        } catch {
            await socket.close()
            throw (error as? WebSocketError).map { RexControl.rexFailure($0) } ?? error
        }
    }

    public func pause() { socket.pause() }
    public func resume() { socket.resume() }
    public func close() async { await socket.close() }
}
