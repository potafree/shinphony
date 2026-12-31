import Foundation

public enum ProtoLiteError: Error, Equatable, Sendable {
    case truncated
    case malformedVarint
    case unsupportedWireType(UInt64)
    case invalidFieldNumber(UInt64)
    case invalidLength(UInt64)
    case missingRequiredField(String)
}

public struct TransportInstruction: Equatable, Hashable, Sendable {
    public let protocolVersion: UInt32?
    public let oldNum: UInt64?
    public let newNum: UInt64?
    public let ackNum: UInt64?
    public let throwawayNum: UInt64?
    public let diff: Data?
    public let chaff: Data?

    public init(
        protocolVersion: UInt32? = nil,
        oldNum: UInt64? = nil,
        newNum: UInt64? = nil,
        ackNum: UInt64? = nil,
        throwawayNum: UInt64? = nil,
        diff: Data? = nil,
        chaff: Data? = nil
    ) {
        self.protocolVersion = protocolVersion
        self.oldNum = oldNum
        self.newNum = newNum
        self.ackNum = ackNum
        self.throwawayNum = throwawayNum
        self.diff = diff
        self.chaff = chaff
    }

    public func encoded() -> Data {
        var writer = ProtoWriter()
        if let protocolVersion { writer.writeVarintField(1, UInt64(protocolVersion)) }
        if let oldNum { writer.writeVarintField(2, oldNum) }
        if let newNum { writer.writeVarintField(3, newNum) }
        if let ackNum { writer.writeVarintField(4, ackNum) }
        if let throwawayNum { writer.writeVarintField(5, throwawayNum) }
        if let diff { writer.writeBytesField(6, diff) }
        if let chaff { writer.writeBytesField(7, chaff) }
        return writer.takeBytes()
    }

    public static func decode(_ data: Data) throws -> TransportInstruction {
        var reader = ProtoReader(data)
        var protocolVersion: UInt32?
        var oldNum: UInt64?
        var newNum: UInt64?
        var ackNum: UInt64?
        var throwawayNum: UInt64?
        var diff: Data?
        var chaff: Data?

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (1, .varint):
                protocolVersion = UInt32(truncatingIfNeeded: try reader.readVarint())
            case (2, .varint):
                oldNum = try reader.readVarint()
            case (3, .varint):
                newNum = try reader.readVarint()
            case (4, .varint):
                ackNum = try reader.readVarint()
            case (5, .varint):
                throwawayNum = try reader.readVarint()
            case (6, .lengthDelimited):
                diff = try reader.readLengthDelimited()
            case (7, .lengthDelimited):
                chaff = try reader.readLengthDelimited()
            default:
                try reader.skip(header.wireType)
            }
        }

        return TransportInstruction(
            protocolVersion: protocolVersion,
            oldNum: oldNum,
            newNum: newNum,
            ackNum: ackNum,
            throwawayNum: throwawayNum,
            diff: diff,
            chaff: chaff
        )
    }
}

public enum HostInstruction: Equatable, Hashable, Sendable {
    case hostBytes(Data)
    case resize(width: Int32, height: Int32)
    case echoAck(UInt64)
}

public struct HostMessage: Equatable, Hashable, Sendable {
    public let instructions: [HostInstruction]

    public init(instructions: [HostInstruction] = []) {
        self.instructions = instructions
    }

    public func encoded() -> Data {
        var writer = ProtoWriter()
        for instruction in instructions {
            writer.writeBytesField(1, Self.encodeHostInstruction(instruction))
        }
        return writer.takeBytes()
    }

    public static func decode(_ data: Data) throws -> HostMessage {
        var reader = ProtoReader(data)
        var instructions: [HostInstruction] = []

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (1, .lengthDelimited):
                instructions.append(try decodeHostInstruction(try reader.readLengthDelimited()))
            default:
                try reader.skip(header.wireType)
            }
        }

        return HostMessage(instructions: instructions)
    }

    private static func encodeHostInstruction(_ instruction: HostInstruction) -> Data {
        var writer = ProtoWriter()
        switch instruction {
        case .hostBytes(let bytes):
            var hostBytes = ProtoWriter()
            hostBytes.writeBytesField(4, bytes)
            writer.writeBytesField(2, hostBytes.takeBytes())
        case .resize(let width, let height):
            var resize = ProtoWriter()
            resize.writeVarintField(5, UInt64(bitPattern: Int64(width)))
            resize.writeVarintField(6, UInt64(bitPattern: Int64(height)))
            writer.writeBytesField(3, resize.takeBytes())
        case .echoAck(let value):
            var echo = ProtoWriter()
            echo.writeVarintField(8, value)
            writer.writeBytesField(7, echo.takeBytes())
        }
        return writer.takeBytes()
    }

    private static func decodeHostInstruction(_ data: Data) throws -> HostInstruction {
        var reader = ProtoReader(data)
        var result: HostInstruction?

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (2, .lengthDelimited):
                result = try decodeHostBytes(try reader.readLengthDelimited())
            case (3, .lengthDelimited):
                result = try decodeHostResize(try reader.readLengthDelimited())
            case (7, .lengthDelimited):
                result = try decodeHostEchoAck(try reader.readLengthDelimited())
            default:
                try reader.skip(header.wireType)
            }
        }

        guard let result else {
            throw ProtoLiteError.missingRequiredField("HostInstruction")
        }
        return result
    }

    private static func decodeHostBytes(_ data: Data) throws -> HostInstruction {
        var reader = ProtoReader(data)
        var bytes = Data()

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (4, .lengthDelimited):
                bytes = try reader.readLengthDelimited()
            default:
                try reader.skip(header.wireType)
            }
        }

        return .hostBytes(bytes)
    }

    private static func decodeHostResize(_ data: Data) throws -> HostInstruction {
        var reader = ProtoReader(data)
        var width: Int32 = 0
        var height: Int32 = 0

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (5, .varint):
                width = Int32(truncatingIfNeeded: try reader.readVarint())
            case (6, .varint):
                height = Int32(truncatingIfNeeded: try reader.readVarint())
            default:
                try reader.skip(header.wireType)
            }
        }

        return .resize(width: width, height: height)
    }

    private static func decodeHostEchoAck(_ data: Data) throws -> HostInstruction {
        var reader = ProtoReader(data)
        var ack: UInt64 = 0

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (8, .varint):
                ack = try reader.readVarint()
            default:
                try reader.skip(header.wireType)
            }
        }

        return .echoAck(ack)
    }
}

public enum UserInstruction: Equatable, Hashable, Sendable {
    case keystroke(Data)
    case resize(width: Int32, height: Int32)
}

public struct UserMessage: Equatable, Hashable, Sendable {
    public let instructions: [UserInstruction]

    public init(instructions: [UserInstruction] = []) {
        self.instructions = instructions
    }

    public func encoded() -> Data {
        var writer = ProtoWriter()
        for instruction in instructions {
            writer.writeBytesField(1, Self.encodeUserInstruction(instruction))
        }
        return writer.takeBytes()
    }

    public static func decode(_ data: Data) throws -> UserMessage {
        var reader = ProtoReader(data)
        var instructions: [UserInstruction] = []

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (1, .lengthDelimited):
                instructions.append(try decodeUserInstruction(try reader.readLengthDelimited()))
            default:
                try reader.skip(header.wireType)
            }
        }

        return UserMessage(instructions: instructions)
    }

    private static func encodeUserInstruction(_ instruction: UserInstruction) -> Data {
        var writer = ProtoWriter()
        switch instruction {
        case .keystroke(let bytes):
            var keystroke = ProtoWriter()
            keystroke.writeBytesField(4, bytes)
            writer.writeBytesField(2, keystroke.takeBytes())
        case .resize(let width, let height):
            var resize = ProtoWriter()
            resize.writeVarintField(5, UInt64(bitPattern: Int64(width)))
            resize.writeVarintField(6, UInt64(bitPattern: Int64(height)))
            writer.writeBytesField(3, resize.takeBytes())
        }
        return writer.takeBytes()
    }

    private static func decodeUserInstruction(_ data: Data) throws -> UserInstruction {
        var reader = ProtoReader(data)
        var result: UserInstruction?

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (2, .lengthDelimited):
                result = try decodeKeystroke(try reader.readLengthDelimited())
            case (3, .lengthDelimited):
                result = try decodeResize(try reader.readLengthDelimited())
            default:
                try reader.skip(header.wireType)
            }
        }

        guard let result else {
            throw ProtoLiteError.missingRequiredField("UserInstruction")
        }
        return result
    }

    private static func decodeKeystroke(_ data: Data) throws -> UserInstruction {
        var reader = ProtoReader(data)
        var bytes = Data()

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (4, .lengthDelimited):
                bytes = try reader.readLengthDelimited()
            default:
                try reader.skip(header.wireType)
            }
        }

        return .keystroke(bytes)
    }

    private static func decodeResize(_ data: Data) throws -> UserInstruction {
        var reader = ProtoReader(data)
        var width: Int32 = 0
        var height: Int32 = 0

        while !reader.isAtEnd {
            let header = try reader.readFieldHeader()
            switch (header.field, header.wireType) {
            case (5, .varint):
                width = Int32(truncatingIfNeeded: try reader.readVarint())
            case (6, .varint):
                height = Int32(truncatingIfNeeded: try reader.readVarint())
            default:
                try reader.skip(header.wireType)
            }
        }

        return .resize(width: width, height: height)
    }
}

private enum ProtoWireType: UInt64 {
    case varint = 0
    case fixed64 = 1
    case lengthDelimited = 2
    case fixed32 = 5

    static func fromValue(_ value: UInt64) throws -> ProtoWireType {
        guard let wireType = ProtoWireType(rawValue: value) else {
            throw ProtoLiteError.unsupportedWireType(value)
        }
        return wireType
    }
}

private struct ProtoWriter {
    private var bytes: [UInt8] = []

    mutating func writeTag(_ fieldNumber: UInt64, _ wireType: ProtoWireType) {
        writeVarint((fieldNumber << 3) | wireType.rawValue)
    }

    mutating func writeVarintField(_ number: UInt64, _ value: UInt64) {
        writeTag(number, .varint)
        writeVarint(value)
    }

    mutating func writeBytesField(_ number: UInt64, _ value: Data) {
        writeTag(number, .lengthDelimited)
        writeVarint(UInt64(value.count))
        bytes.append(contentsOf: value)
    }

    mutating func writeVarint(_ value: UInt64) {
        var remaining = value
        while remaining >= 0x80 {
            bytes.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        bytes.append(UInt8(remaining))
    }

    func takeBytes() -> Data {
        Data(bytes)
    }
}

private struct ProtoReader {
    private let bytes: [UInt8]
    private var offset = 0

    init(_ data: Data) {
        self.bytes = [UInt8](data)
    }

    var isAtEnd: Bool { offset >= bytes.count }

    mutating func readFieldHeader() throws -> (field: UInt64, wireType: ProtoWireType) {
        let key = try readVarint()
        let field = key >> 3
        guard field > 0 else {
            throw ProtoLiteError.invalidFieldNumber(field)
        }
        return (field: field, wireType: try ProtoWireType.fromValue(key & 0x07))
    }

    mutating func readVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift = 0

        while shift < 64 {
            guard offset < bytes.count else {
                throw ProtoLiteError.truncated
            }
            let byte = bytes[offset]
            offset += 1
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
        }

        throw ProtoLiteError.malformedVarint
    }

    mutating func readLengthDelimited() throws -> Data {
        let rawLength = try readVarint()
        let length = try safeLength(rawLength)
        guard length <= bytes.count - offset else {
            throw ProtoLiteError.truncated
        }
        let start = offset
        offset += length
        return Data(bytes[start..<offset])
    }

    mutating func skip(_ wireType: ProtoWireType) throws {
        switch wireType {
        case .varint:
            _ = try readVarint()
        case .fixed64:
            try skipBytes(8)
        case .lengthDelimited:
            try skipBytes(try safeLength(try readVarint()))
        case .fixed32:
            try skipBytes(4)
        }
    }

    private mutating func skipBytes(_ count: Int) throws {
        guard count >= 0 else {
            throw ProtoLiteError.invalidLength(UInt64(bitPattern: Int64(count)))
        }
        guard count <= bytes.count - offset else {
            throw ProtoLiteError.truncated
        }
        offset += count
    }

    private func safeLength(_ rawLength: UInt64) throws -> Int {
        guard rawLength <= UInt64(Int.max) else {
            throw ProtoLiteError.invalidLength(rawLength)
        }
        return Int(rawLength)
    }
}
