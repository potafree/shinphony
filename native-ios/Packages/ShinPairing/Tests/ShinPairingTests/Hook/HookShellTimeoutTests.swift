import Foundation
import ShinConnect
import ShinConnectTesting
import XCTest
@testable import ShinPairing

/// SH-1 (#611): a Hook command whose channel ignores cancellation (an `exitStatus` that never returns) still ends
/// at its time limit.
final class HookShellTimeoutTests: XCTestCase {
    func testTimeoutReturnsEvenWhenTheBodyIgnoresCancellation() async throws {
        let gate = HangGate()
        defer { gate.open() }
        let started = Date()
        do {
            _ = try await withTimeout(.milliseconds(300)) { await gate.wait() }
            XCTFail("the body never finishes, yet withTimeout returned a value")
        } catch {
            XCTAssertEqual(error as? HookShellError, .connection)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3 + 0.5)
    }

    func testTimeoutKeepsTheBodysValueAndError() async throws {
        let value = try await withTimeout(.seconds(5)) { 7 }
        XCTAssertEqual(value, 7)
        do {
            _ = try await withTimeout(.seconds(5)) { () async throws -> Int in throw HookShellError.outputLimit }
            XCTFail("error swallowed")
        } catch {
            XCTAssertEqual(error as? HookShellError, .outputLimit)
        }
    }

    func testCancellingTheCallerEndsWithCancellation() async throws {
        let gate = HangGate()
        defer { gate.open() }
        let task = Task { try await withTimeout(.seconds(30)) { await gate.wait() } }
        try await Task.sleep(for: .milliseconds(100))
        let cancelledAt = Date()
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("returned a value")
        } catch {
            XCTAssertTrue(error is CancellationError, "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(cancelledAt), 0.5)
    }

    func testAShellCommandWhoseExitStatusHangsEndsAtTheLimit() async throws {
        let channel = HangingExitChannel()
        let shell = ChainHookShell(connection: OneChannelConnection(channel: channel), commandLimit: .milliseconds(300))
        let started = Date()
        do {
            _ = try await shell.run("status", input: nil)
            XCTFail("a hung exit status answered")
        } catch {
            XCTAssertEqual(error as? HookShellError, .connection)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 0.3 + 0.5)
        channel.release()
    }
}

/// Never resumes until `open()` (or 3 s after creation, so a broken timeout fails instead of hanging the run);
/// ignores cancellation, like an uncancellable await.
private final class HangGate: @unchecked Sendable {
    private let lock = NSLock()
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init() {
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [weak self] in self?.open() }
    }

    func wait() async {
        await withCheckedContinuation { cont in
            let ready: Bool = lock.withLock {
                if isOpen { return true }
                waiters.append(cont)
                return false
            }
            if ready { cont.resume() }
        }
    }

    func open() {
        let pending: [CheckedContinuation<Void, Never>] = lock.withLock {
            isOpen = true
            defer { waiters = [] }
            return waiters
        }
        for w in pending { w.resume() }
    }
}

private final class HangingExitChannel: ByteChannel, @unchecked Sendable {
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let gate = HangGate()

    init() {
        let (out, outCont) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        let (err, errCont) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        output = out
        errors = err
        outCont.finish()
        errCont.finish()
    }

    func write(_ data: Data) async throws {}
    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? {
        await gate.wait()
        return nil
    }
    func close() async {}
    func release() { gate.open() }
}

private struct OneChannelConnection: ChainConnection {
    let channel: HangingExitChannel
    var plan: ConnectionPlan {
        ConnectionPlan(jumps: [], target: Hop(scope: .target, host: "h", port: 22, username: "u",
                                              credential: .password(credentialID: "c")), route: .directTCPIP)
    }
    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { channel }
    func exec(_ command: String) async throws -> any ByteChannel { channel }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { channel }
    func openSFTPStream() async throws -> any ByteChannel { channel }
    func close() async {}
}
