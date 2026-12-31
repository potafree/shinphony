import Foundation

/// Separates the finite binary snapshot from live VT without a
/// capture/polling race: split record headers and split APCs are handled,
/// and both stages are capped. Live bytes that arrive while the snapshot
/// converts are queued and follow it in order. `convert` is the snapshot
/// bridge (`RexSnapshot.converter` in the RexSnapshot package); an error it
/// throws other than a `RexFailure` is `snapshot_unsupported`.
public final class RexTerminalDecoder: @unchecked Sendable {
    public static let maxBytes = 4 * 1024 * 1024
    public static let maxControlBytes = 8192
    public typealias Converter = @Sendable (Data) async throws -> Data

    public let output: AsyncThrowingStream<Data, Error>
    private let sink: AsyncThrowingStream<Data, Error>.Continuation
    private let onControl: @Sendable ([String: Any]) -> Void
    private let convert: Converter
    private let readiness = RexPromise<Void>()
    private let lock = NSLock()

    private var snapshot = Data()
    private var waiting = Data()
    private var header = [UInt8]()
    private var remaining = 0
    private var envelope = false
    private var converting = false
    private var live = false
    private var closed = false
    private var apcState = 0
    private var apc = [UInt8]()
    private var storedNonce: String?

    public var nonce: String? {
        get { lock.withLock { storedNonce } }
        set { lock.withLock { storedNonce = newValue } }
    }

    public init(onControl: @escaping @Sendable ([String: Any]) -> Void, convert: @escaping Converter) {
        self.onControl = onControl
        self.convert = convert
        var sink: AsyncThrowingStream<Data, Error>.Continuation!
        output = AsyncThrowingStream { sink = $0 }
        self.sink = sink
    }

    /// Completes once the snapshot is restored and live bytes flow.
    public func ready() async throws {
        try await readiness.value()
    }

    public func add(_ data: Data) {
        lock.lock()
        defer { lock.unlock() }
        if closed { return }
        if live {
            vt([UInt8](data))
            return
        }
        if converting {
            guard waiting.count + data.count <= Self.maxBytes else {
                failLocked(RexFailure("output_limit"))
                return
            }
            waiting.append(data)
            return
        }
        let bytes = [UInt8](data)
        var offset = 0
        do {
            while offset < bytes.count {
                let count = remaining > 0
                    ? min(bytes.count - offset, remaining)
                    : min(bytes.count - offset, 10 - header.count)
                guard snapshot.count + count <= Self.maxBytes else { throw RexFailure("snapshot_limit") }
                let part = bytes[offset..<(offset + count)]
                snapshot.append(contentsOf: part)
                offset += count
                if remaining > 0 {
                    remaining -= count
                    continue
                }
                header.append(contentsOf: part)
                guard header.count == 10 else { continue }
                let record = header
                header.removeAll(keepingCapacity: true)
                if !envelope {
                    guard Array(record[0..<8]) == Array("GHOSTSNP".utf8), le16(record, 8) == 1 else {
                        throw RexFailure("unsupported_snapshot")
                    }
                    envelope = true
                    continue
                }
                let tag = le16(record, 0)
                let length = Int(le32(record, 2))
                guard length <= Self.maxBytes else { throw RexFailure("snapshot_limit") }
                remaining = length
                if tag == 6 {
                    guard length == 0 else { throw RexFailure("invalid_snapshot") }
                    converting = true
                    if offset < bytes.count { waiting.append(contentsOf: bytes[offset...]) }
                    let captured = snapshot
                    snapshot = Data()
                    Task { await finishSnapshot(captured) }
                    return
                }
            }
        } catch {
            failLocked(error)
        }
    }

    private func finishSnapshot(_ captured: Data) async {
        do {
            let restored = try await convert(captured)
            lock.withLock {
                if closed { return }
                sink.yield(restored)
                live = true
                let queued = [UInt8](waiting)
                waiting = Data()
                vt(queued)
                readiness.succeed(())
            }
        } catch let failure as RexFailure {
            fail(failure)
        } catch {
            fail(RexFailure("snapshot_unsupported"))
        }
    }

    private func vt(_ bytes: [UInt8]) {
        var text = [UInt8]()
        text.reserveCapacity(bytes.count)
        for b in bytes {
            switch apcState {
            case 0:
                if b == 27 { apcState = 1 } else { text.append(b) }
            case 1:
                if b == 95 {
                    apcState = 2
                    apc.removeAll(keepingCapacity: true)
                } else {
                    text.append(27)
                    text.append(b)
                    apcState = 0
                }
            case 2:
                if b == 27 {
                    apcState = 3
                } else if apc.count < Self.maxControlBytes {
                    apc.append(b)
                } else {
                    failLocked(RexFailure("control_limit"))
                    return
                }
            default:
                if b == 92 {
                    deliverControl(String(decoding: apc, as: UTF8.self))
                    apc.removeAll(keepingCapacity: true)
                    apcState = 0
                } else {
                    apc.append(27)
                    apc.append(b)
                    apcState = 2
                }
            }
        }
        if !text.isEmpty && !closed { sink.yield(Data(text)) }
    }

    private func deliverControl(_ raw: String) {
        guard let nonce = storedNonce else { return }
        let prefix = "rex1;\(nonce);"
        guard raw.hasPrefix(prefix), let value = RexJSONCoding.object(String(raw.dropFirst(prefix.count))) else {
            return
        }
        onControl(value)
    }

    public func fail(_ error: Error) {
        lock.withLock { failLocked(error) }
    }

    private func failLocked(_ error: Error) {
        if closed { return }
        readiness.fail(error)
        sink.finish(throwing: error)
        closed = true
    }

    public func close() {
        lock.withLock {
            readiness.fail(RexFailure("disconnected"))
            closed = true
            snapshot = Data()
            waiting = Data()
            apc.removeAll()
            sink.finish()
        }
    }

    private func le16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) | UInt16(b[at + 1]) << 8 }
    private func le32(_ b: [UInt8], _ at: Int) -> UInt32 {
        UInt32(b[at]) | UInt32(b[at + 1]) << 8 | UInt32(b[at + 2]) << 16 | UInt32(b[at + 3]) << 24
    }
}
