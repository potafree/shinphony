import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// A remote end that records `close()`; its incoming stream ends on close.
final class FakeRemote: ForwardRemote, @unchecked Sendable {
    let incoming: AsyncThrowingStream<Data, Error>
    private let cont: AsyncThrowingStream<Data, Error>.Continuation
    private let lock = NSLock()
    private var closedFlag = false

    init() {
        (incoming, cont) = AsyncThrowingStream.makeStream(of: Data.self)
    }

    var closed: Bool { lock.withLock { closedFlag } }
    func write(_ data: Data) async throws {}
    func sendEOF() async throws {}
    func acknowledge(_ count: Int) {}
    func close() async {
        lock.withLock { closedFlag = true }
        cont.finish()
    }
}

/// Opens hand out remotes the test resolves by hand.
final class ManualOpener: @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [CheckedContinuation<ForwardRemote, Error>] = []
    private var calls = 0

    var callCount: Int { lock.withLock { calls } }

    func open() async throws -> ForwardRemote {
        try await withCheckedThrowingContinuation { cont in
            lock.withLock {
                calls += 1
                waiting.append(cont)
            }
        }
    }

    func resolve(_ result: Result<ForwardRemote, Error>) {
        let c: CheckedContinuation<ForwardRemote, Error>? = lock.withLock { waiting.isEmpty ? nil : waiting.removeFirst() }
        c?.resume(with: result)
    }
}

/// An owner the test ends by hand (stands in for the SSH session).
final class ManualOwner: @unchecked Sendable {
    private let lock = NSLock()
    private var onEnd: (@Sendable (Error?) -> Void)?
    private var closes = 0
    var failClose = false

    var watching: Bool { lock.withLock { onEnd != nil } }
    var closeCount: Int { lock.withLock { closes } }

    func watch(_ onEnd: @escaping @Sendable (Error?) -> Void) -> @Sendable () -> Void {
        lock.withLock { self.onEnd = onEnd }
        return { [weak self] in self?.lock.withLock { self?.onEnd = nil } }
    }

    func end(_ error: Error?) {
        let f = lock.withLock { onEnd }
        f?(error)
    }

    func close() throws {
        lock.withLock { closes += 1 }
        if failClose { throw POSIXError(.ECONNABORTED) }
    }
}

/// NR-25: the forward's lifecycle contract with a fake channel opener and
/// owner (port of t/web_preview_tunnel's cases that inject `openChannel`).
final class LocalForwardContractTests: ShinSSHTestCase {
    private func forward(_ opener: ManualOpener, owner: ManualOwner? = nil,
                         timeout: Duration? = nil) throws -> LocalForward {
        let closeOwner: (@Sendable () async throws -> Void)? = owner.map { o in { @Sendable in try o.close() } }
        let f = try LocalForward(localPort: 0, opener: { _ in try await opener.open() },
                                 channelOpenTimeout: timeout, closeOwner: closeOwner)
        if let owner { f.watchOwner { owner.watch($0) } }
        return f
    }

    private func collect(_ f: LocalForward) -> ErrorLog {
        let log = ErrorLog()
        Task { for await e in f.errors { log.append(e) } }
        return log
    }

    func testDroppingForwardStopsOwnerWatchAndListener() async throws {
        let owner = ManualOwner()
        var f: LocalForward? = try forward(ManualOpener(), owner: owner)
        let port = try XCTUnwrap(f?.localPort)
        XCTAssertTrue(owner.watching)
        f = nil
        XCTAssertFalse(owner.watching)
        let closed = await waitUntil(1) { owner.closeCount == 1 }
        XCTAssertNotNil(closed)
        let refused = await connectFails(port: port)
        XCTAssertTrue(refused)
    }

    func testTransportCloseErrorStillCompletesSafeIdempotentDisposal() async throws {
        let owner = ManualOwner()
        owner.failClose = true
        let f = try forward(ManualOpener(), owner: owner)
        let port = f.localPort
        async let one: Void = f.close()
        async let two: Void = f.close()
        _ = await (one, two)
        await f.waitUntilClosed()
        XCTAssertEqual(owner.closeCount, 1)
        XCTAssertTrue(f.isClosed)
        let refused = await connectFails(port: port)
        XCTAssertTrue(refused)
    }

    func testOwnerEndingWithoutErrorClosesWithoutReporting() async throws {
        let owner = ManualOwner()
        let f = try forward(ManualOpener(), owner: owner)
        let log = collect(f)
        owner.end(SSHError.closed)
        try await withTimeout(2) { await f.waitUntilClosed() }
        XCTAssertTrue(f.isClosed)
        XCTAssertEqual(log.count, 0)
    }

    func testOwnerFailureIsReportedBeforeCleanup() async throws {
        let owner = ManualOwner()
        let f = try forward(ManualOpener(), owner: owner)
        owner.end(SSHError.disconnected(code: -13, message: "SSH disconnected unexpectedly"))
        try await withTimeout(2) { await f.waitUntilClosed() }
        var errors: [Error] = []
        for await e in f.errors { errors.append(e) }
        XCTAssertEqual(errors.count, 1)
        XCTAssertEqual((errors.first as? SSHError)?.kind, .network)
        XCTAssertTrue(f.isClosed)
    }

    private func cancelDuringOpen(lateError: Bool) async throws {
        let opener = ManualOpener()
        let f = try forward(opener, timeout: .milliseconds(150))
        let log = collect(f)
        let port = f.localPort
        try await blocking {
            let c = try TCPConn.connect(port: port)
            try c.send("GET / HTTP/1.1\r\nHost: localhost\r\n\r\n")
            c.close()
        }
        _ = await waitUntil(2) { opener.callCount == 1 }
        XCTAssertEqual(opener.callCount, 1)
        try await Task.sleep(nanoseconds: 250_000_000)
        XCTAssertEqual(log.count, 0, "\(log.all)")
        let late = FakeRemote()
        opener.resolve(lateError ? .failure(POSIXError(.ECONNREFUSED)) : .success(late))
        try await Task.sleep(nanoseconds: 20_000_000)
        if !lateError {
            let destroyed = await waitUntil(1) { late.closed }
            XCTAssertNotNil(destroyed, "late channel not destroyed")
        }
        XCTAssertEqual(log.count, 0, "\(log.all)")
        XCTAssertFalse(f.isClosed)
        await f.close()
    }

    func testCancelDuringChannelOpenReportsNoErrorLateSuccess() async throws {
        try await cancelDuringOpen(lateError: false)
    }

    func testCancelDuringChannelOpenReportsNoErrorLateError() async throws {
        try await cancelDuringOpen(lateError: true)
    }

    func testLiveBrowserChannelTimeoutIsReportedAndLateChannelDestroyed() async throws {
        let opener = ManualOpener()
        let f = try forward(opener, timeout: .milliseconds(100))
        let log = collect(f)
        let c = try await blocking { try TCPConn.connect(port: f.localPort) }
        defer { c.close() }
        let reported = await waitUntil(2) { log.count == 1 }
        XCTAssertNotNil(reported)
        XCTAssertEqual(log.all.first as? LocalForwardError, .channelOpenTimedOut)
        let late = FakeRemote()
        opener.resolve(.success(late))
        let destroyed = await waitUntil(1) { late.closed }
        XCTAssertNotNil(destroyed)
        XCTAssertEqual(f.lateDestroyedCount, 1)
        c.setTimeout(2)
        let end = try await blocking { try c.recvSome() }
        XCTAssertNil(end)
        await f.close()
    }

    func testClosingTunnelPromptlyDestroysALateOpeningChannel() async throws {
        let opener = ManualOpener()
        let f = try forward(opener)
        let log = collect(f)
        let c = try await blocking { try TCPConn.connect(port: f.localPort) }
        defer { c.close() }
        _ = await waitUntil(2) { opener.callCount == 1 }
        try await withTimeout(1) { await f.close() }
        let late = FakeRemote()
        opener.resolve(.success(late))
        let destroyed = await waitUntil(1) { late.closed }
        XCTAssertNotNil(destroyed)
        XCTAssertEqual(log.count, 0, "\(log.all)")
    }
}

final class ErrorLog: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [Error] = []
    func append(_ e: Error) { lock.withLock { items.append(e) } }
    var count: Int { lock.withLock { items.count } }
    var all: [Error] { lock.withLock { items } }
}
#endif
