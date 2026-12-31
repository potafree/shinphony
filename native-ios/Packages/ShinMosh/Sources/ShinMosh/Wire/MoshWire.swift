import Foundation

public enum MoshDirection: Sendable, Equatable, Hashable {
    case toServer
    case toClient
}

public enum MoshWireError: Error, Equatable, Sendable {
    case truncated
    case invalidMTU(Int)
    case fragmentIncomplete
    case fragmentHeaderTooSmall
    case missingFragment(Int)
}

public enum MoshWire {
    public static let protocolVersion: UInt32 = 2
    public static let packetHeaderBytes = 12
    public static let fragmentHeaderBytes = 10
    private static let directionBit: UInt64 = 0x8000_0000_0000_0000
    private static let sequenceMask: UInt64 = 0x7FFF_FFFF_FFFF_FFFF

    public static func timestamp16(_ nowMilliseconds: Int64) -> UInt16 {
        var value = UInt16(truncatingIfNeeded: nowMilliseconds & 0xFFFF)
        if value == 65535 {
            value -= 1
        }
        return value
    }

    public static func timestampDiff(newer: UInt16, older: UInt16) -> UInt16 {
        newer &- older
    }

    public static func directionalSequence(sequence: UInt64, direction: MoshDirection) -> UInt64 {
        let bit: UInt64 = direction == .toClient ? directionBit : 0
        return (sequence & sequenceMask) | bit
    }

    public static func splitDirectionalSequence(
        _ directionalSequence: UInt64
    ) -> (sequence: UInt64, direction: MoshDirection) {
        let direction: MoshDirection = (directionalSequence & directionBit) != 0 ? .toClient : .toServer
        return (sequence: directionalSequence & sequenceMask, direction: direction)
    }

    public static func uint16Bytes(_ value: UInt16) -> Data {
        Data([UInt8((value >> 8) & 0xFF), UInt8(value & 0xFF)])
    }

    public static func uint64Bytes(_ value: UInt64) -> Data {
        Data([
            UInt8((value >> 56) & 0xFF),
            UInt8((value >> 48) & 0xFF),
            UInt8((value >> 40) & 0xFF),
            UInt8((value >> 32) & 0xFF),
            UInt8((value >> 24) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8(value & 0xFF),
        ])
    }

    public static func readUInt16(_ data: Data, at offset: Int) throws -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else {
            throw MoshWireError.truncated
        }
        let base = data.startIndex + offset
        return (UInt16(data[base]) << 8) | UInt16(data[base + 1])
    }

    public static func readUInt64(_ data: Data, at offset: Int) throws -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else {
            throw MoshWireError.truncated
        }
        let base = data.startIndex + offset
        var value: UInt64 = 0
        for index in 0..<8 {
            value = (value << 8) | UInt64(data[base + index])
        }
        return value
    }
}

public struct MoshPacket: Equatable, Hashable, Sendable {
    public let sequence: UInt64
    public let direction: MoshDirection
    public let timestamp: UInt16
    public let timestampReply: UInt16
    public let payload: Data

    public init(
        sequence: UInt64,
        direction: MoshDirection,
        timestamp: UInt16,
        timestampReply: UInt16,
        payload: Data
    ) {
        self.sequence = sequence
        self.direction = direction
        self.timestamp = timestamp
        self.timestampReply = timestampReply
        self.payload = payload
    }
}

public enum MoshPacketCodec {
    public static func encode(_ packet: MoshPacket) -> Data {
        var output = Data()
        output.reserveCapacity(MoshWire.packetHeaderBytes + packet.payload.count)
        output.append(
            MoshWire.uint64Bytes(
                MoshWire.directionalSequence(sequence: packet.sequence, direction: packet.direction)
            )
        )
        output.append(MoshWire.uint16Bytes(packet.timestamp))
        output.append(MoshWire.uint16Bytes(packet.timestampReply))
        output.append(packet.payload)
        return output
    }

    public static func decode(_ data: Data) throws -> MoshPacket {
        let directionalSequence = try MoshWire.readUInt64(data, at: 0)
        let split = MoshWire.splitDirectionalSequence(directionalSequence)
        let timestamp = try MoshWire.readUInt16(data, at: 8)
        let timestampReply = try MoshWire.readUInt16(data, at: 10)
        let payloadStart = data.startIndex + MoshWire.packetHeaderBytes
        let payload = Data(data[payloadStart..<data.endIndex])
        return MoshPacket(
            sequence: split.sequence,
            direction: split.direction,
            timestamp: timestamp,
            timestampReply: timestampReply,
            payload: payload
        )
    }
}

public struct MoshFragment: Equatable, Hashable, Sendable {
    public let id: UInt64
    public let fragmentNumber: UInt16
    public let finalFragment: Bool
    public let contents: Data

    public init(id: UInt64, fragmentNumber: UInt16, finalFragment: Bool, contents: Data) {
        self.id = id
        self.fragmentNumber = fragmentNumber
        self.finalFragment = finalFragment
        self.contents = contents
    }

    public func encoded() -> Data {
        let combined: UInt16 = (finalFragment ? 0x8000 : 0) | (fragmentNumber & 0x7FFF)
        var output = Data()
        output.reserveCapacity(MoshWire.fragmentHeaderBytes + contents.count)
        output.append(MoshWire.uint64Bytes(id))
        output.append(MoshWire.uint16Bytes(combined))
        output.append(contents)
        return output
    }

    public static func decode(_ data: Data) throws -> MoshFragment {
        guard data.count >= MoshWire.fragmentHeaderBytes else {
            throw MoshWireError.fragmentHeaderTooSmall
        }
        let id = try MoshWire.readUInt64(data, at: 0)
        let combined = try MoshWire.readUInt16(data, at: 8)
        let payloadStart = data.startIndex + MoshWire.fragmentHeaderBytes
        return MoshFragment(
            id: id,
            fragmentNumber: combined & 0x7FFF,
            finalFragment: (combined & 0x8000) != 0,
            contents: Data(data[payloadStart..<data.endIndex])
        )
    }
}

public struct MoshFragmenter: Sendable {
    public init() {}

    public func makeFragments(
        messageId: UInt64,
        encodedInstruction: Data,
        mtu: Int
    ) throws -> [MoshFragment] {
        guard mtu > MoshWire.fragmentHeaderBytes else {
            throw MoshWireError.invalidMTU(mtu)
        }

        let maxFragmentData = mtu - MoshWire.fragmentHeaderBytes
        if encodedInstruction.isEmpty {
            return [
                MoshFragment(
                    id: messageId,
                    fragmentNumber: 0,
                    finalFragment: true,
                    contents: Data()
                )
            ]
        }

        var fragments: [MoshFragment] = []
        var offset = 0
        var index: UInt16 = 0
        let total = encodedInstruction.count
        while offset < total {
            let end = min(offset + maxFragmentData, total)
            let startIdx = encodedInstruction.startIndex + offset
            let endIdx = encodedInstruction.startIndex + end
            fragments.append(
                MoshFragment(
                    id: messageId,
                    fragmentNumber: index & 0x7FFF,
                    finalFragment: end == total,
                    contents: Data(encodedInstruction[startIdx..<endIdx])
                )
            )
            offset = end
            index &+= 1
        }
        return fragments
    }
}

public struct MoshFragmentAssembly: Sendable {
    private var currentId: UInt64?
    private var fragments: [Int: Data] = [:]
    private var totalFragments: Int?

    public init() {}

    public mutating func reset() {
        currentId = nil
        fragments.removeAll()
        totalFragments = nil
    }

    public mutating func add(_ fragment: MoshFragment) -> Bool {
        if currentId != fragment.id {
            reset()
            currentId = fragment.id
        }

        let index = Int(fragment.fragmentNumber)
        if let known = totalFragments, index >= known {
            return false
        }
        if fragment.finalFragment {
            if let known = totalFragments, known != index + 1 {
                return false
            }
            totalFragments = index + 1
            fragments = fragments.filter { $0.key <= index }
        }
        fragments[index] = fragment.contents

        guard let total = totalFragments else { return false }
        return fragments.count == total
    }

    public mutating func assembled() throws -> Data {
        guard let total = totalFragments else {
            throw MoshWireError.fragmentIncomplete
        }
        var output = Data()
        for index in 0..<total {
            guard let chunk = fragments[index] else {
                throw MoshWireError.missingFragment(index)
            }
            output.append(chunk)
        }
        reset()
        return output
    }
}
