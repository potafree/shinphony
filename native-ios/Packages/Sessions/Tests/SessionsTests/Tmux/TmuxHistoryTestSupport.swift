import Compression
import Foundation
@testable import Sessions

/// Shared fixtures for the NR-35 tmux local-history port. The fake sideband
/// answers the real command text (it parses `since=`/`covered=` back out of
/// it), so the tests prove the protocol and the fixture cannot drift apart.
enum HistoryFixture {
    static let context = TmuxStatusContext(
        sessionPrefix: "lh", windowIndex: "0", windowName: "pane")

    static let pane = TmuxHistoryPane(
        cols: 80, rows: 24, currentTty: "/dev/ttys001",
        statusContext: context, liveGeneration: 0)

    static let environment = TmuxHistoryEnvironment()

    static func labels(_ from: Int, _ to: Int) -> [String] {
        guard to > from else { return [] }
        return (from..<to).map { "row \($0)" }
    }

    static func screenRows(_ count: Int = 24) -> [String] {
        (0..<count).map { "screen-\($0)" }
    }

    /// One sync/page answer in the plain wire format.
    static func answer(
        history: Int, rows: Int, kind: String, lines: [String],
        screen: [String]? = nil
    ) -> String {
        var out = "\(TmuxHistory.infoMarker) 1 0 0 \(history) 3\n"
        out += "\(TmuxHistory.rowsMarker) \(rows) \(kind)\n"
        for line in lines { out += line + "\n" }
        if let screen {
            out += TmuxHistory.screenMarker + "\n"
            for line in screen { out += line + "\n" }
        }
        return out
    }

    static func gzipAnswer(_ text: String) -> String {
        let stream = gzip(Array(text.utf8))
        return "\(TmuxHistory.gzipMarker)\n\(Data(stream).base64EncodedString())\n"
    }

    /// A real gzip stream (raw DEFLATE from Apple's COMPRESSION_ZLIB plus the
    /// gzip wrapper), so the decoder is exercised against the same bytes a
    /// host's `gzip -c` produces. The CRC is filled in, not faked.
    static func gzip(_ input: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: input.count + 4096)
        let scratch = UnsafeMutablePointer<UInt8>.allocate(
            capacity: compression_encode_scratch_buffer_size(COMPRESSION_ZLIB))
        defer { scratch.deallocate() }
        let produced = input.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                compression_encode_buffer(
                    dst.baseAddress!, dst.count, src.baseAddress!, src.count,
                    scratch, COMPRESSION_ZLIB)
            }
        }
        precondition(produced > 0, "gzip fixture could not compress")
        var stream: [UInt8] = [0x1f, 0x8b, 0x08, 0x00, 0, 0, 0, 0, 0x00, 0x03]
        stream += out.prefix(produced)
        stream += littleEndian(crc32(input))
        stream += littleEndian(UInt32(truncatingIfNeeded: input.count))
        return stream
    }

    private static func littleEndian(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xff), UInt8((value >> 8) & 0xff),
            UInt8((value >> 16) & 0xff), UInt8((value >> 24) & 0xff),
        ]
    }

    private static let crcTable: [UInt32] = (0..<256).map { index -> UInt32 in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value & 1) == 1 ? 0xedb8_8320 ^ (value >> 1) : value >> 1
        }
        return value
    }

    static func crc32(_ bytes: [UInt8]) -> UInt32 {
        var crc: UInt32 = 0xffff_ffff
        for byte in bytes {
            crc = crcTable[Int((crc ^ UInt32(byte)) & 0xff)] ^ (crc >> 8)
        }
        return crc ^ 0xffff_ffff
    }
}

/// Answers the history commands the way the host's shell would: a cold or
/// incremental sync prints `info`, then the requested rows, then the screen;
/// a page prints the rows above the snapshot. Commands that are not history
/// captures still get an answer (the success callback is the point).
final class FakeHistorySideband: @unchecked Sendable {
    struct ChannelFailure: Error {}

    private let lock = NSLock()
    private var storedHistorySize: Int
    private var storedCommands: [String] = []
    private var storedSyncRows: [Int] = []

    let panes: Int
    let delay: TimeInterval
    let compressed: Bool
    let failCapture: Bool

    init(
        historySize: Int = 3000, panes: Int = 1, delay: TimeInterval = 0,
        compressed: Bool = true, failCapture: Bool = false
    ) {
        storedHistorySize = historySize
        self.panes = panes
        self.delay = delay
        self.compressed = compressed
        self.failCapture = failCapture
    }

    var historySize: Int {
        lock.lock()
        defer { lock.unlock() }
        return storedHistorySize
    }

    var commands: [String] {
        lock.lock()
        defer { lock.unlock() }
        return storedCommands
    }

    var syncRows: [Int] {
        lock.lock()
        defer { lock.unlock() }
        return storedSyncRows
    }

    var captureExecutions: Int {
        commands.filter { $0.contains("capture-pane") }.count
    }

    func grow(_ rows: Int) {
        lock.lock()
        defer { lock.unlock() }
        storedHistorySize += rows
    }

    func run(_ command: String) async throws -> String {
        lock.lock()
        storedCommands.append(command)
        let size = storedHistorySize
        lock.unlock()
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        if failCapture, command.contains("capture-pane") {
            throw ChannelFailure()
        }
        guard command.contains(TmuxHistory.syncMarker)
            || command.contains(TmuxHistory.pageMarker)
        else { return "" }
        let text: String
        if command.contains(TmuxHistory.pageMarker) {
            text = pageAnswer(command: command, historySize: size)
        } else {
            text = syncAnswer(command: command, historySize: size)
        }
        return compressed ? HistoryFixture.gzipAnswer(text) : text
    }

    private func syncAnswer(command: String, historySize: Int) -> String {
        let panesField = panes
        if panesField != 1 {
            return "\(TmuxHistory.infoMarker) \(panesField) 0 0 \(historySize) 24\n"
                + "\(TmuxHistory.skipMarker) panes\n"
        }
        let since = intValue(named: "since=", in: command) ?? -1
        let cold = TmuxHistory.coldLines
        let overlap = TmuxHistory.syncOverlap
        let rows: Int
        let kind: String
        if since < 0 || since > historySize || historySize - since > cold {
            rows = min(cold, historySize)
            kind = "full"
        } else {
            rows = historySize - since + overlap
            kind = "incr"
        }
        recordSyncRows(rows)
        let start = max(0, historySize - rows)
        let lines = HistoryFixture.labels(start, historySize)
        return "\(TmuxHistory.infoMarker) 1 0 0 \(historySize) 24\n"
            + "\(TmuxHistory.rowsMarker) \(rows) \(kind)\n"
            + lines.map { $0 + "\n" }.joined()
            + TmuxHistory.screenMarker + "\n"
            + HistoryFixture.screenRows().map { $0 + "\n" }.joined()
    }

    private func pageAnswer(command: String, historySize: Int) -> String {
        let since = intValue(named: "since=", in: command) ?? historySize
        let covered = intValue(named: "covered=", in: command) ?? 0
        let page = TmuxHistory.pageLines
        let moved = max(0, historySize - since)
        let start = min(moved + covered + page, historySize)
        let end = moved + covered + 1
        let rows = max(0, start - end + 1)
        recordSyncRows(rows)
        let lines = HistoryFixture.labels(start - rows, start)
        return "\(TmuxHistory.infoMarker) 1 0 0 \(historySize) 24\n"
            + "\(TmuxHistory.rowsMarker) \(rows) page\n"
            + lines.map { $0 + "\n" }.joined()
    }

    private func recordSyncRows(_ rows: Int) {
        lock.lock()
        storedSyncRows.append(rows)
        lock.unlock()
    }

    private func intValue(named name: String, in command: String) -> Int? {
        guard let range = command.range(of: name) else { return nil }
        var digits = ""
        for character in command[range.upperBound...] {
            if character.isNumber { digits.append(character) } else { break }
        }
        return Int(digits)
    }
}
