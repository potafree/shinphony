import Darwin
import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// PW-D1 (#979): a local forward learns that its session ended from the session itself (teardown observers and
/// an edge-triggered watch on the socket), never from a polling timer.
final class LocalForwardEventDrivenTests: ShinSSHTestCase {
    private var sshd: TestSSHD!
    private var http: LoopbackTCPServer!

    override func setUpWithError() throws {
        sshd = try TestSSHD(options: .init(tcpipClosePort: 9))
        http = try LoopbackTCPServer { HTTPFixture.serve($0) }
    }

    override func tearDown() {
        http?.stop()
        http = nil
        sshd?.stop()
        sshd = nil
    }

    private func loggedIn() async throws -> SSHSession {
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10), keepaliveInterval: nil))
        let fp = sshd.hostFingerprint
        let key = sshd.clientKey
        try await withTimeout(60) {
            try await session.connect { $0.sha256Fingerprint == fp }
            try await session.authenticate(username: TestSSHD.user, privateKey: key)
        }
        return session
    }

    func testLocalForwardSourceHasNoPollingTimer() throws {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ShinSSH/LocalForward+SSH.swift")
        let text = try String(contentsOf: source, encoding: .utf8)
        XCTAssertFalse(text.contains("makeTimerSource"), "LocalForward+SSH.swift still polls with a timer")
    }

    func testServerSocketCloseWithNoChannelEndsForwardWithinOneSecond() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let watching = await waitUntil(2) { session.core.queue.sync { session.core.endObserverCount } == 1 }
        XCTAssertNotNil(watching, "the forward never registered an end observer")
        XCTAssertEqual(session.core.queue.sync { session.core.channels.count }, 0)
        let t0 = ContinuousClock.now
        sshd.killServer()
        try await withTimeout(1) { await fwd.waitUntilClosed() }
        let elapsed = ContinuousClock.now - t0
        print("PWD1-METRIC idle_server_close_to_forward_closed=\(elapsed)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
        XCTAssertNotNil(session.core.queue.sync { session.core.failure })
    }

    func testIdleWatchedSessionDoesNotWakeWhileNothingHappens() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        _ = await waitUntil(2) { session.core.queue.sync { session.core.endObserverCount } == 1 }
        let before = session.core.queue.sync { session.core.idleWatchWakes }
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let wakes = session.core.queue.sync { session.core.idleWatchWakes } - before
        print("PWD1-METRIC idle_watch_wakes_1500ms=\(wakes)")
        XCTAssertLessThanOrEqual(wakes, 1, "the idle forward woke \(wakes) times in 1.5 s")
        XCTAssertFalse(fwd.isClosed)
        await fwd.close()
        await session.close()
    }

    func testCancellingTheObserverStopsTheWatch() async throws {
        let session = try await loggedIn()
        let fired = LockedBox(false)
        let cancel = session.core.addEndObserver { _ in fired.set(true) }
        _ = await waitUntil(2) { session.core.queue.sync { session.core.endObserverCount } == 1 }
        cancel()
        let gone = await waitUntil(2) { session.core.queue.sync { session.core.endObserverCount } == 0 }
        XCTAssertNotNil(gone)
        XCTAssertFalse(session.core.queue.sync { session.core.idleWatchArmed })
        await session.close()
        XCTAssertFalse(fired.get())
    }

    func testObserverAddedAfterTeardownFiresAtOnce() async throws {
        let session = try await loggedIn()
        await session.close()
        let fired = LockedBox(false)
        _ = session.core.addEndObserver { _ in fired.set(true) }
        let done = await waitUntil(1) { fired.get() }
        XCTAssertNotNil(done)
    }
}

final class LockedBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    func get() -> T { lock.withLock { value } }
    func set(_ v: T) { lock.withLock { value = v } }
}

#endif
