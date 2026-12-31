import Foundation
import XCTest
@testable import Sessions

/// A `PersistentShellChannel` over a real local `/bin/sh` subprocess, so
/// the framing is exercised against an actual shell stdin.
final class RealShellChannel: PersistentShellChannel, @unchecked Sendable {
    private let process = Process()
    private let stdinPipe = Pipe()
    private var dataHandler: (@Sendable (Data) -> Void)?
    private var stderrHandler: (@Sendable (Data) -> Void)?
    private var closeHandler: (@Sendable (SidebandChannelClose) -> Void)?
    private let lock = NSLock()
    private var closed = false

    init() {
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-s"]
        process.standardInput = stdinPipe
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        stdout.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { self?.dataHandler?(data) }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if !data.isEmpty { self?.stderrHandler?(data) }
        }
        process.terminationHandler = { [weak self] _ in
            self?.fireClose()
        }
        try? process.run()
    }

    func installHandlers(onData: @escaping @Sendable (Data) -> Void,
                         onStderr: @escaping @Sendable (Data) -> Void,
                         onClose: @escaping @Sendable (SidebandChannelClose) -> Void) {
        lock.lock()
        dataHandler = onData
        stderrHandler = onStderr
        closeHandler = onClose
        lock.unlock()
    }

    func send(_ data: Data) throws {
        try stdinPipe.fileHandleForWriting.write(contentsOf: data)
    }

    func close() {
        try? stdinPipe.fileHandleForWriting.close()
        if process.isRunning { process.terminate() }
        fireClose()
    }

    private func fireClose() {
        let first = lock.withLock { () -> Bool in
            if closed { return false }
            closed = true
            return true
        }
        if first { closeHandler?(.ended) }
    }
}

final class RealShellChannelTests: XCTestCase {
    private func makeRunner() -> PersistentCommandRunner {
        PersistentCommandRunner(open: { RealShellChannel() }, defaultTimeout: 3)
    }

    /// Round 2 P2-1: `cat` must not block on (or consume) the shell's stdin.
    func testCatReturnsAtOnceWithEmptyOutputAndNextCommandWorks() async throws {
        let runner = makeRunner()
        let start = Date()
        let cat = try await runner.run("cat")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        XCTAssertEqual(cat.output, "")
        XCTAssertEqual(cat.status, 0)
        let echo = try await runner.run("echo ok")
        XCTAssertEqual(echo.output, "ok\n")
        await runner.close()
    }

    /// Round 2 P2-1: `read x` hits EOF on /dev/null at once and fails
    /// non-zero quickly; the next command still works.
    func testReadFailsQuicklyAndNextCommandWorks() async throws {
        let runner = makeRunner()
        let start = Date()
        do {
            _ = try await runner.run("read x")
            XCTFail("expected commandFailed")
        } catch let error as SidebandError {
            guard case .commandFailed(let status, _, _) = error else {
                return XCTFail("got \(error)")
            }
            XCTAssertEqual(status, 1)
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
        let echo = try await runner.run("echo ok")
        XCTAssertEqual(echo.output, "ok\n")
        await runner.close()
    }

    /// Round 3 P3-1: more than 10 status digits is not a marker (and must
    /// not overflow Int); scanning continues to a later valid marker.
    func testMarkerParseCapsStatusDigitsAtTen() {
        let oversized = Data("\n\u{1e}TOK:1234567890123456789\u{1f}\n".utf8)
        XCTAssertNil(SidebandMarker.parse(bytes: [UInt8](oversized), token: "TOK", from: 0))

        let tenDigits = Data("\n\u{1e}TOK:1234567890\u{1f}\n".utf8)
        XCTAssertEqual(SidebandMarker.parse(bytes: [UInt8](tenDigits), token: "TOK", from: 0)?.status, 1234567890)

        let mixed = Data("\n\u{1e}TOK:1234567890123456789\u{1f}\n\u{1e}TOK:3\u{1f}\n".utf8)
        XCTAssertEqual(SidebandMarker.parse(bytes: [UInt8](mixed), token: "TOK", from: 0)?.status, 3)
    }
}
