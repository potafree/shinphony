import CryptoKit
import Foundation

/// RFC 6455 opcodes. No extension is ever negotiated, so RSV bits and
/// reserved opcodes are protocol errors.
public enum WebSocketOpcode: UInt8, Sendable {
    case continuation = 0x0
    case text = 0x1
    case binary = 0x2
    case close = 0x8
    case ping = 0x9
    case pong = 0xA

    var isControl: Bool { rawValue & 0x8 != 0 }
}

/// The side that receives the frames a parser reads.
public enum WebSocketRole: Sendable {
    case client
    case server
}

public struct WebSocketFrame: Equatable, Sendable {
    public var fin: Bool
    public var opcode: WebSocketOpcode
    public var payload: Data

    public init(fin: Bool, opcode: WebSocketOpcode, payload: Data) {
        self.fin = fin
        self.opcode = opcode
        self.payload = payload
    }
}

public enum WebSocketMessage: Equatable, Sendable {
    case text(String)
    case binary(Data)
}

public enum WebSocketEvent: Equatable, Sendable {
    case message(WebSocketMessage)
    case ping(Data)
    case pong(Data)
    case close(code: UInt16?, reason: String)
}

public enum WebSocketError: Error, Equatable, Sendable {
    case handshake(String)
    case protocolViolation(String)
    case messageTooBig
    case invalidUTF8
    case closed(code: UInt16?)
    case timeout

    /// The close code this side sends when it fails the connection (§7.4.1).
    public var closeCode: UInt16 {
        switch self {
        case .protocolViolation: return 1002
        case .messageTooBig: return 1009
        case .invalidUTF8: return 1007
        case .handshake, .closed, .timeout: return 1000
        }
    }
}

public enum WebSocketFrameEncoder {
    public static func randomMask() -> [UInt8] {
        var generator = SystemRandomNumberGenerator()
        let value = generator.next() as UInt32
        return [UInt8(value >> 24), UInt8((value >> 16) & 0xff), UInt8((value >> 8) & 0xff), UInt8(value & 0xff)]
    }

    /// `mask` is required for frames a client sends and forbidden for
    /// frames a server sends (§5.1).
    public static func encode(_ opcode: WebSocketOpcode, payload: Data, fin: Bool = true, mask: [UInt8]?) -> Data {
        var out = [UInt8]()
        out.reserveCapacity(payload.count + 14)
        out.append((fin ? 0x80 : 0) | opcode.rawValue)
        let maskBit: UInt8 = mask == nil ? 0 : 0x80
        let count = payload.count
        if count < 126 {
            out.append(maskBit | UInt8(count))
        } else if count <= 0xffff {
            out.append(maskBit | 126)
            out.append(UInt8(count >> 8))
            out.append(UInt8(count & 0xff))
        } else {
            out.append(maskBit | 127)
            let length = UInt64(count)
            for shift in stride(from: 56, through: 0, by: -8) {
                out.append(UInt8((length >> UInt64(shift)) & 0xff))
            }
        }
        if let mask {
            precondition(mask.count == 4)
            out.append(contentsOf: mask)
            var index = 0
            for byte in payload {
                out.append(byte ^ mask[index & 3])
                index += 1
            }
        } else {
            out.append(contentsOf: payload)
        }
        return Data(out)
    }

    public static func closePayload(code: UInt16?, reason: String = "") -> Data {
        guard let code else { return Data() }
        return Data([UInt8(code >> 8), UInt8(code & 0xff)]) + Data(reason.utf8.prefix(123))
    }
}

/// Incremental frame reader. Bytes may arrive split anywhere; a frame
/// whose announced length exceeds `maxPayload` is refused from its header.
public struct WebSocketFrameParser: Sendable {
    public let role: WebSocketRole
    public let maxPayload: Int
    private var buffer: [UInt8] = []
    private var start = 0

    public init(role: WebSocketRole, maxPayload: Int) {
        self.role = role
        self.maxPayload = maxPayload
    }

    public mutating func push(_ data: Data) throws -> [WebSocketFrame] {
        buffer.append(contentsOf: data)
        var frames: [WebSocketFrame] = []
        while let frame = try next() {
            frames.append(frame)
        }
        if start > 0, start >= buffer.count / 2 || start > 1 << 16 {
            buffer.removeFirst(start)
            start = 0
        }
        return frames
    }

    private mutating func next() throws -> WebSocketFrame? {
        let available = buffer.count - start
        guard available >= 2 else { return nil }
        let b0 = buffer[start], b1 = buffer[start + 1]
        guard b0 & 0x70 == 0 else { throw WebSocketError.protocolViolation("reserved bits") }
        guard let opcode = WebSocketOpcode(rawValue: b0 & 0x0f) else {
            throw WebSocketError.protocolViolation("reserved opcode")
        }
        let fin = b0 & 0x80 != 0
        let masked = b1 & 0x80 != 0
        switch role {
        case .client where masked: throw WebSocketError.protocolViolation("masked server frame")
        case .server where !masked: throw WebSocketError.protocolViolation("unmasked client frame")
        default: break
        }
        var headerLength = 2
        var length = UInt64(b1 & 0x7f)
        if length == 126 {
            guard available >= 4 else { return nil }
            length = UInt64(buffer[start + 2]) << 8 | UInt64(buffer[start + 3])
            guard length >= 126 else { throw WebSocketError.protocolViolation("non-minimal length") }
            headerLength = 4
        } else if length == 127 {
            guard available >= 10 else { return nil }
            length = 0
            for i in 0..<8 { length = length << 8 | UInt64(buffer[start + 2 + i]) }
            guard length >> 63 == 0 else { throw WebSocketError.protocolViolation("64-bit length high bit") }
            guard length > 0xffff else { throw WebSocketError.protocolViolation("non-minimal length") }
            headerLength = 10
        }
        if opcode.isControl {
            guard fin else { throw WebSocketError.protocolViolation("fragmented control frame") }
            guard length <= 125 else { throw WebSocketError.protocolViolation("control frame too long") }
        }
        guard length <= UInt64(maxPayload) else { throw WebSocketError.messageTooBig }
        let maskLength = masked ? 4 : 0
        let total = headerLength + maskLength + Int(length)
        guard available >= total else { return nil }
        let payloadStart = start + headerLength + maskLength
        var payload = Array(buffer[payloadStart..<(payloadStart + Int(length))])
        if masked {
            let key = Array(buffer[(start + headerLength)..<(start + headerLength + 4)])
            for i in payload.indices { payload[i] ^= key[i & 3] }
        }
        start += total
        return WebSocketFrame(fin: fin, opcode: opcode, payload: Data(payload))
    }
}

/// Reassembles fragmented messages (§5.4), passing control frames that
/// arrive between fragments through immediately.
public struct WebSocketMessageAssembler: Sendable {
    public let maxMessageBytes: Int
    private var fragmentOpcode: WebSocketOpcode?
    private var parts = Data()

    public init(maxMessageBytes: Int) {
        self.maxMessageBytes = maxMessageBytes
    }

    public mutating func accept(_ frame: WebSocketFrame) throws -> WebSocketEvent? {
        switch frame.opcode {
        case .ping: return .ping(frame.payload)
        case .pong: return .pong(frame.payload)
        case .close: return try Self.close(frame.payload)
        case .continuation:
            guard let opcode = fragmentOpcode else {
                throw WebSocketError.protocolViolation("continuation without a message")
            }
            try append(frame.payload)
            guard frame.fin else { return nil }
            fragmentOpcode = nil
            let data = parts
            parts = Data()
            return .message(try Self.message(opcode, data))
        case .text, .binary:
            guard fragmentOpcode == nil else {
                throw WebSocketError.protocolViolation("data frame inside a fragmented message")
            }
            if frame.fin {
                guard frame.payload.count <= maxMessageBytes else { throw WebSocketError.messageTooBig }
                return .message(try Self.message(frame.opcode, frame.payload))
            }
            fragmentOpcode = frame.opcode
            parts = Data()
            try append(frame.payload)
            return nil
        }
    }

    private mutating func append(_ payload: Data) throws {
        guard parts.count + payload.count <= maxMessageBytes else { throw WebSocketError.messageTooBig }
        parts.append(payload)
    }

    private static func message(_ opcode: WebSocketOpcode, _ data: Data) throws -> WebSocketMessage {
        if opcode == .binary { return .binary(data) }
        guard let text = String(data: data, encoding: .utf8) else { throw WebSocketError.invalidUTF8 }
        return .text(text)
    }

    private static func close(_ payload: Data) throws -> WebSocketEvent {
        if payload.isEmpty { return .close(code: nil, reason: "") }
        guard payload.count >= 2 else { throw WebSocketError.protocolViolation("one-byte close payload") }
        let bytes = [UInt8](payload)
        let code = UInt16(bytes[0]) << 8 | UInt16(bytes[1])
        guard isValidCloseCode(code) else { throw WebSocketError.protocolViolation("close code \(code)") }
        guard let reason = String(data: Data(bytes[2...]), encoding: .utf8) else { throw WebSocketError.invalidUTF8 }
        return .close(code: code, reason: reason)
    }

    static func isValidCloseCode(_ code: UInt16) -> Bool {
        switch code {
        case 1000...1003, 1007...1014: return true
        case 3000...4999: return true
        default: return false
        }
    }
}

/// Client opening handshake (§4.1). No extensions are offered, so a
/// response that names one is refused.
public struct WebSocketHandshake: Sendable {
    public static let guid = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    public static let maxHeadBytes = 16 * 1024

    public let host: String
    public let path: String
    public let protocols: [String]
    public let key: String

    public init(host: String, path: String, protocols: [String], key: String? = nil) {
        self.host = host
        self.path = path
        self.protocols = protocols
        if let key {
            self.key = key
        } else {
            var generator = SystemRandomNumberGenerator()
            self.key = Data((0..<16).map { _ in UInt8.random(in: 0...255, using: &generator) }).base64EncodedString()
        }
    }

    public var request: Data {
        var lines = [
            "GET \(path) HTTP/1.1",
            "Host: \(host)",
            "Upgrade: websocket",
            "Connection: Upgrade",
            "Sec-WebSocket-Key: \(key)",
            "Sec-WebSocket-Version: 13",
        ]
        if !protocols.isEmpty { lines.append("Sec-WebSocket-Protocol: \(protocols.joined(separator: ", "))") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    public static func acceptValue(for key: String) -> String {
        Data(Insecure.SHA1.hash(data: Data((key + guid).utf8))).base64EncodedString()
    }

    /// Returns the negotiated subprotocol.
    @discardableResult
    public func validate(responseHead head: String) throws -> String? {
        var lines = head.components(separatedBy: "\r\n")
        let status = lines.removeFirst().split(separator: " ", maxSplits: 2)
        guard status.count >= 2, status[0].hasPrefix("HTTP/1.1"), status[1] == "101" else {
            throw WebSocketError.handshake("status \(status.dropFirst().first ?? "")")
        }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = headers[name].map { "\($0), \(value)" } ?? value
        }
        guard headers["upgrade"]?.lowercased() == "websocket" else { throw WebSocketError.handshake("upgrade") }
        let connection = (headers["connection"] ?? "").lowercased().split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard connection.contains("upgrade") else { throw WebSocketError.handshake("connection") }
        guard headers["sec-websocket-accept"] == Self.acceptValue(for: key) else {
            throw WebSocketError.handshake("accept")
        }
        guard headers["sec-websocket-extensions"] == nil else { throw WebSocketError.handshake("extensions") }
        let chosen = headers["sec-websocket-protocol"]
        if protocols.isEmpty {
            guard chosen == nil else { throw WebSocketError.handshake("protocol") }
        } else {
            guard let chosen, protocols.contains(chosen) else { throw WebSocketError.handshake("protocol") }
        }
        return chosen
    }

    /// Splits a response head (without its blank line) from the frame
    /// bytes that may follow it; nil until the head is complete.
    public static func splitHead(_ data: Data) throws -> (head: String, rest: Data)? {
        let terminator = Data("\r\n\r\n".utf8)
        guard let range = data.range(of: terminator) else {
            if data.count > maxHeadBytes { throw WebSocketError.handshake("response head too large") }
            return nil
        }
        guard range.lowerBound - data.startIndex <= maxHeadBytes else {
            throw WebSocketError.handshake("response head too large")
        }
        let head = String(decoding: data[data.startIndex..<range.lowerBound], as: UTF8.self)
        return (head, Data(data[range.upperBound...]))
    }
}
