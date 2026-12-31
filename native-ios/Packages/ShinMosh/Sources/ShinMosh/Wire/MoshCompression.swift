import Compression
import Foundation

public enum MoshCompressionAlgorithm: Sendable, Equatable {
    case zlib
}

public enum MoshCompressionError: Error, Equatable, Sendable {
    case invalidCompressedData
    case unsupportedAlgorithm
}

public struct MoshCompressionCodec: Sendable {
    public static let maxInflatedBytes = 8 * 1024 * 1024
    private static let chunkSize = 64 * 1024

    public init() {}

    public func compress(_ data: Data, algorithm: MoshCompressionAlgorithm = .zlib) throws -> Data {
        if data.isEmpty { return Data() }
        switch algorithm {
        case .zlib:
            let deflated = try runDeflate(data)
            let checksum = Self.adler32(data)
            var output = Data()
            output.reserveCapacity(2 + deflated.count + 4)
            output.append(contentsOf: [0x78, 0x9C])
            output.append(deflated)
            output.append(contentsOf: [
                UInt8((checksum >> 24) & 0xFF),
                UInt8((checksum >> 16) & 0xFF),
                UInt8((checksum >> 8) & 0xFF),
                UInt8(checksum & 0xFF),
            ])
            return output
        }
    }

    public func decompress(_ data: Data, algorithm: MoshCompressionAlgorithm = .zlib) throws -> Data {
        if data.isEmpty { return Data() }
        switch algorithm {
        case .zlib:
            guard data.count >= 6 else {
                throw MoshCompressionError.invalidCompressedData
            }
            let start = data.startIndex
            let cmf = data[start]
            let flg = data[start + 1]
            guard (cmf & 0x0F) == 8,
                  (cmf >> 4) <= 7,
                  ((UInt16(cmf) << 8) | UInt16(flg)) % 31 == 0,
                  (flg & 0x20) == 0
            else {
                throw MoshCompressionError.invalidCompressedData
            }

            let trailerStart = data.endIndex - 4
            let expectedAdler = (UInt32(data[trailerStart]) << 24)
                | (UInt32(data[trailerStart + 1]) << 16)
                | (UInt32(data[trailerStart + 2]) << 8)
                | UInt32(data[trailerStart + 3])

            let rawDeflate = Data(data[(start + 2)..<trailerStart])
            let decoded = try runInflate(rawDeflate, maxBytes: Self.maxInflatedBytes)
            guard !decoded.isEmpty else {
                throw MoshCompressionError.invalidCompressedData
            }
            guard Self.adler32(decoded) == expectedAdler else {
                throw MoshCompressionError.invalidCompressedData
            }
            return decoded
        }
    }

    public func uncompress(_ data: Data, algorithm: MoshCompressionAlgorithm = .zlib) throws -> Data {
        try decompress(data, algorithm: algorithm)
    }

    private func runDeflate(_ input: Data) throws -> Data {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_ENCODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw MoshCompressionError.invalidCompressedData
        }
        defer { compression_stream_destroy(stream) }

        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        try input.withUnsafeBytes { rawInput in
            guard let baseAddress = rawInput.bindMemory(to: UInt8.self).baseAddress else {
                return
            }
            stream.pointee.src_ptr = baseAddress
            stream.pointee.src_size = rawInput.count

            while true {
                stream.pointee.dst_ptr = dstBuffer
                stream.pointee.dst_size = Self.chunkSize
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = Self.chunkSize - stream.pointee.dst_size
                if produced > 0 {
                    output.append(dstBuffer, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    continue
                case COMPRESSION_STATUS_END:
                    return
                default:
                    throw MoshCompressionError.invalidCompressedData
                }
            }
        }
        return output
    }

    private func runInflate(_ input: Data, maxBytes: Int) throws -> Data {
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw MoshCompressionError.invalidCompressedData
        }
        defer { compression_stream_destroy(stream) }

        let dstBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: Self.chunkSize)
        defer { dstBuffer.deallocate() }

        var output = Data()
        try input.withUnsafeBytes { rawInput in
            guard let baseAddress = rawInput.bindMemory(to: UInt8.self).baseAddress else {
                throw MoshCompressionError.invalidCompressedData
            }
            stream.pointee.src_ptr = baseAddress
            stream.pointee.src_size = rawInput.count

            while true {
                stream.pointee.dst_ptr = dstBuffer
                stream.pointee.dst_size = Self.chunkSize
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                let produced = Self.chunkSize - stream.pointee.dst_size
                if produced > 0 {
                    guard produced <= maxBytes - output.count else {
                        throw MoshCompressionError.invalidCompressedData
                    }
                    output.append(dstBuffer, count: produced)
                }
                switch status {
                case COMPRESSION_STATUS_OK:
                    if produced == 0 && stream.pointee.src_size == 0 {
                        throw MoshCompressionError.invalidCompressedData
                    }
                case COMPRESSION_STATUS_END:
                    guard stream.pointee.src_size == 0 else {
                        throw MoshCompressionError.invalidCompressedData
                    }
                    return
                default:
                    throw MoshCompressionError.invalidCompressedData
                }
            }
        }
        return output
    }

    private static func adler32(_ data: Data) -> UInt32 {
        let mod: UInt32 = 65521
        var s1: UInt32 = 1
        var s2: UInt32 = 0
        data.withUnsafeBytes { rawBuffer in
            guard let bytes = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = rawBuffer.count
            var i = 0
            while i < count {
                let end = min(i + 5552, count)
                while i < end {
                    s1 &+= UInt32(bytes[i])
                    s2 &+= s1
                    i += 1
                }
                s1 %= mod
                s2 %= mod
            }
        }
        return (s2 << 16) | s1
    }
}
