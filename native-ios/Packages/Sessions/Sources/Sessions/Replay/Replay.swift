import CryptoKit
import Foundation

/// `shinphony.term-replay.v1` — the shared replay format of spike_plan.md
/// §4.1 (SP-09; the native-ios/tool/make_replay.py writer must produce
/// byte-identical files from the same records).
///
/// Layout: one JSON header line (sorted keys, `\n`-terminated), then
/// records of `uint32be delay_ms, uint32be length, payload[length]`.
/// The header carries record_count, total_bytes (payload only),
/// declared_duration_ms (the sum of the record delays; flood = all
/// zero), and payload_sha256 over the record framing bytes exactly as
/// written. Reader limits: header 64 KiB, one record 4 MiB, total
/// payload 64 MiB, at most 1_000_000 records. Anything truncated,
/// oversized or inconsistent is a typed `ReplayError`, never a crash
/// or a partial parse.

public enum ReplayMode: String, Codable, Equatable {
    case paced
    case flood
}

public struct ReplayHeader: Codable, Equatable {
    public var schema: String
    public var id: String
    public var name: String
    public var description: String
    public var source: String
    public var columns: Int
    public var rows: Int
    public var mode: ReplayMode
    public var declaredDurationMs: Int
    public var recordCount: Int
    public var totalBytes: Int
    public var payloadSha256: String

    enum CodingKeys: String, CodingKey {
        case schema, id, name, description, source, columns, rows, mode
        case declaredDurationMs = "declared_duration_ms"
        case recordCount = "record_count"
        case totalBytes = "total_bytes"
        case payloadSha256 = "payload_sha256"
    }
}

public struct ReplayRecord: Equatable {
    public var delayMs: Int
    public var data: Data
    public init(delayMs: Int, data: Data) {
        self.delayMs = delayMs
        self.data = data
    }
}

public struct Replay: Equatable {
    public var header: ReplayHeader
    public var records: [ReplayRecord]
    public var totalDelayMs: Int { records.reduce(0) { $0 + $1.delayMs } }
    public var payloadBytes: Int { records.reduce(0) { $0 + $1.data.count } }
}

public enum ReplayError: Error, Equatable {
    case truncatedHeader
    case headerTooLarge
    case invalidHeader(String)
    case unsupportedSchema(String)
    case truncatedRecord(offset: Int)
    case recordTooLarge(length: Int)
    case truncatedPayload(offset: Int)
    case countMismatch(expected: Int, actual: Int)
    case totalBytesMismatch(expected: Int, actual: Int)
    case durationMismatch(declared: Int, actual: Int)
    case checksumMismatch(expected: String, actual: String)
    case limitExceeded(String)
    case floodDelayNotZero
    case emptyRecord
}

public enum ReplayFile {
    public static let schema = "shinphony.term-replay.v1"
    public static let maxHeaderBytes = 64 * 1024
    public static let maxRecordBytes = 4 * 1024 * 1024
    public static let maxTotalPayloadBytes = 64 * 1024 * 1024
    public static let maxRecordCount = 1_000_000

    /// SHA-256 over record framing bytes (delay, length, payload), the
    /// same definition make_replay.py uses for payload_sha256.
    static func framingSha256(records: [ReplayRecord]) -> String {
        var hasher = SHA256()
        for record in records {
            hasher.update(data: Data(be32(record.delayMs)))
            hasher.update(data: Data(be32(record.data.count)))
            hasher.update(data: record.data)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func be32(_ value: Int) -> [UInt8] {
        let v = UInt32(truncatingIfNeeded: value)
        return [UInt8((v >> 24) & 0xff), UInt8((v >> 16) & 0xff),
                UInt8((v >> 8) & 0xff), UInt8(v & 0xff)]
    }

    static func readBe32(_ bytes: [UInt8], at offset: Int) -> Int {
        (Int(bytes[offset]) << 24) | (Int(bytes[offset + 1]) << 16)
            | (Int(bytes[offset + 2]) << 8) | Int(bytes[offset + 3])
    }

    static func headerBytes(_ header: ReplayHeader) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var data = try encoder.encode(header)
        data.append(0x0A)
        return data
    }

    /// Serialize records into a complete replay file. The header's
    /// counts, duration and checksum are computed from the records, so
    /// a serialized file always satisfies the reader's cross-checks.
    public static func serialize(
        id: String, name: String, description: String, source: String,
        columns: Int, rows: Int, mode: ReplayMode,
        records: [ReplayRecord]
    ) throws -> Data {
        guard columns > 0, rows > 0 else {
            throw ReplayError.invalidHeader("columns/rows must be positive")
        }
        guard records.count <= maxRecordCount else {
            throw ReplayError.limitExceeded("record count \(records.count)")
        }
        var totalBytes = 0
        var totalDelay = 0
        for record in records {
            guard !record.data.isEmpty else { throw ReplayError.emptyRecord }
            guard record.data.count <= maxRecordBytes else {
                throw ReplayError.recordTooLarge(length: record.data.count)
            }
            guard record.delayMs >= 0 else {
                throw ReplayError.invalidHeader("negative delay")
            }
            if mode == .flood, record.delayMs != 0 {
                throw ReplayError.floodDelayNotZero
            }
            totalBytes += record.data.count
            totalDelay += record.delayMs
        }
        guard totalBytes <= maxTotalPayloadBytes else {
            throw ReplayError.limitExceeded("total payload \(totalBytes)")
        }
        let header = ReplayHeader(
            schema: schema, id: id, name: name, description: description,
            source: source, columns: columns, rows: rows, mode: mode,
            declaredDurationMs: totalDelay, recordCount: records.count,
            totalBytes: totalBytes,
            payloadSha256: framingSha256(records: records))
        var out = try headerBytes(header)
        guard out.count <= maxHeaderBytes + 1 else {
            throw ReplayError.headerTooLarge
        }
        for record in records {
            out.append(contentsOf: be32(record.delayMs))
            out.append(contentsOf: be32(record.data.count))
            out.append(record.data)
        }
        return out
    }

    public static func parse(_ data: Data) throws -> Replay {
        let bytes = [UInt8](data)
        guard let newline = bytes.firstIndex(of: 0x0A) else {
            throw ReplayError.truncatedHeader
        }
        guard newline <= maxHeaderBytes else {
            throw ReplayError.headerTooLarge
        }
        let headerData = Data(bytes[..<newline])
        let header: ReplayHeader
        do {
            header = try JSONDecoder().decode(ReplayHeader.self, from: headerData)
        } catch {
            throw ReplayError.invalidHeader(String(describing: error))
        }
        guard header.schema == schema else {
            throw ReplayError.unsupportedSchema(header.schema)
        }
        guard header.columns > 0, header.rows > 0 else {
            throw ReplayError.invalidHeader("columns/rows must be positive")
        }
        guard header.recordCount >= 0, header.recordCount <= maxRecordCount else {
            throw ReplayError.limitExceeded("record count \(header.recordCount)")
        }
        guard header.totalBytes >= 0, header.totalBytes <= maxTotalPayloadBytes else {
            throw ReplayError.limitExceeded("total bytes \(header.totalBytes)")
        }

        var offset = newline + 1
        var records: [ReplayRecord] = []
        records.reserveCapacity(min(header.recordCount, 4096))
        var framing = Data()
        var totalBytes = 0
        var totalDelay = 0
        while offset < bytes.count {
            guard bytes.count - offset >= 8 else {
                throw ReplayError.truncatedRecord(offset: offset)
            }
            let delay = readBe32(bytes, at: offset)
            let length = readBe32(bytes, at: offset + 4)
            guard length <= maxRecordBytes else {
                throw ReplayError.recordTooLarge(length: length)
            }
            guard length > 0 else {
                throw ReplayError.emptyRecord
            }
            if header.mode == .flood, delay != 0 {
                throw ReplayError.floodDelayNotZero
            }
            let payloadStart = offset + 8
            guard bytes.count - payloadStart >= length else {
                throw ReplayError.truncatedPayload(offset: offset)
            }
            framing.append(contentsOf: bytes[offset..<(payloadStart + length)])
            records.append(ReplayRecord(
                delayMs: delay, data: Data(bytes[payloadStart..<(payloadStart + length)])))
            totalBytes += length
            totalDelay += delay
            guard totalBytes <= maxTotalPayloadBytes else {
                throw ReplayError.limitExceeded("total payload \(totalBytes)")
            }
            offset = payloadStart + length
        }
        guard records.count == header.recordCount else {
            throw ReplayError.countMismatch(
                expected: header.recordCount, actual: records.count)
        }
        guard totalBytes == header.totalBytes else {
            throw ReplayError.totalBytesMismatch(
                expected: header.totalBytes, actual: totalBytes)
        }
        guard totalDelay == header.declaredDurationMs else {
            throw ReplayError.durationMismatch(
                declared: header.declaredDurationMs, actual: totalDelay)
        }
        let actualSha = SHA256.hash(data: framing)
            .map { String(format: "%02x", $0) }.joined()
        guard actualSha == header.payloadSha256 else {
            throw ReplayError.checksumMismatch(
                expected: header.payloadSha256, actual: actualSha)
        }
        return Replay(header: header, records: records)
    }
}
