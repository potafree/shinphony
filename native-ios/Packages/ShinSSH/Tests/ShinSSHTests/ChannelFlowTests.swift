import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// NR-25: opt-in flow limit and half-close on forward channels
/// (`ChannelOptions`). Default channels keep their old behaviour.
final class ChannelFlowTests: ShinSSHTestCase {
    private var sshd: TestSSHD!
    private var servers: [LoopbackTCPServer] = []
    static let high = 1 << 20
    static let low = 256 << 10
    static let chunk = ChannelCore.chunk

    override func setUpWithError() throws {
        sshd = try TestSSHD(options: .init(tcpipClosePort: 9))
    }

    override func tearDown() {
        servers.forEach { $0.stop() }
        servers = []
        sshd?.stop()
        sshd = nil
    }

    private func server(_ handler: @escaping @Sendable (TCPConn) -> Void) throws -> LoopbackTCPServer {
        let s = try LoopbackTCPServer(handler: handler)
        servers.append(s)
        return s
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

    private var flowed: ChannelOptions {
        ChannelOptions(flow: ChannelFlow(high: Self.high, low: Self.low))
    }

    private func snap(_ ch: SSHChannel) -> ChannelFlowSnapshot {
        ch.session.core.queue.sync { ch.core.flowSnapshot }
    }

    private func liveChannels(_ s: SSHSession) -> Int {
        s.core.queue.sync { s.core.channels.count }
    }

    /// Polls `cond` every 10 ms up to `seconds`; returns the elapsed time when it held.
    private func waitFor(_ seconds: Double, _ cond: () -> Bool) async -> Duration? {
        let t0 = ContinuousClock.now
        while ContinuousClock.now - t0 < .seconds(seconds) {
            if cond() { return ContinuousClock.now - t0 }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return cond() ? ContinuousClock.now - t0 : nil
    }

    private func drain(_ ch: SSHChannel, ack: Bool) async throws -> Data {
        var all = Data()
        for try await d in ch.stdout {
            all.append(d)
            if ack { ch.acknowledge(d.count) }
        }
        return all
    }

    func testSlowReaderHoldsAtMostOneMiBPlusOneReadChunk() async throws {
        let size = 8 << 20
        let blob = patternBytes(size)
        let s = try server { c in try? c.send(blob) }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        var maxBuffered = 0
        for _ in 0..<100 {
            maxBuffered = max(maxBuffered, snap(ch).buffered)
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        let st = snap(ch)
        XCTAssertTrue(st.paused, "reader never paused: \(st)")
        XCTAssertGreaterThanOrEqual(maxBuffered, Self.high)
        XCTAssertLessThanOrEqual(maxBuffered, Self.high + Self.chunk, "buffered past the limit")
        print("NR25-METRIC flow_max_buffered=\(maxBuffered) limit=\(Self.high + Self.chunk)")
        let got = try await withTimeout(30) { try await self.drain(ch, ack: true) }
        XCTAssertEqual(got.count, size)
        XCTAssertEqual(sha256Hex(got), sha256Hex(patternBytes(size)))
        await session.close()
    }

    func testPausedReaderResumesOnlyAtOrBelowLowWater() async throws {
        let blob = patternBytes(4 << 20)
        let s = try server { c in try? c.send(blob) }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        _ = await waitFor(15) { snap(ch).paused }
        let before = snap(ch)
        XCTAssertTrue(before.paused)
        ch.acknowledge(before.buffered - Self.low - 1)
        try await Task.sleep(nanoseconds: 100_000_000)
        let mid = snap(ch)
        XCTAssertTrue(mid.paused, "resumed above the low-water mark: \(mid)")
        XCTAssertEqual(mid.buffered, Self.low + 1)
        ch.acknowledge(1)
        let resumed = await waitFor(2) { snap(ch).buffered > Self.low }
        XCTAssertNotNil(resumed, "did not resume at the low-water mark: \(snap(ch))")
        let got = try await withTimeout(30) { try await self.drain(ch, ack: true) }
        XCTAssertEqual(got, patternBytes(4 << 20))
        await session.close()
    }

    func testEOFIsDeliveredWhilePausedWithoutAcks() async throws {
        let size = (3 << 20) / 2
        let blob = patternBytes(size)
        let s = try server { c in try? c.send(blob); c.shutdownWrite(); _ = try? c.recvToEnd() }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        _ = await waitFor(15) { snap(ch).paused }
        let got = try await withTimeout(10) { try await self.drain(ch, ack: false) }
        XCTAssertEqual(got, patternBytes(size))
        await ch.close()
        XCTAssertEqual(liveChannels(session), 0)
        await session.close()
    }

    func testEOFBeyondTheWindowWaitsForAcks() async throws {
        let size = 6 << 20
        let blob = patternBytes(size)
        let s = try server { c in try? c.send(blob); c.shutdownWrite(); _ = try? c.recvToEnd() }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        let counter = ByteCounter()
        let reader = Task { () -> Int in
            for try await d in ch.stdout { counter.add(d.count) }
            counter.finish()
            return counter.total
        }
        try await Task.sleep(nanoseconds: 1_000_000_000)
        XCTAssertFalse(counter.finished, "EOF arrived though the window was shut")
        XCTAssertTrue(snap(ch).paused)
        XCTAssertLessThanOrEqual(counter.total, Self.high + Self.chunk)
        var acked = 0
        let done = await waitFor(20) {
            let t = counter.total
            if t > acked { ch.acknowledge(t - acked); acked = t }
            return counter.finished
        }
        XCTAssertNotNil(done)
        let total = try await reader.value
        XCTAssertEqual(total, size)
        await session.close()
    }

    func testCloseWhilePausedCompletesAndFreesTheChannel() async throws {
        let blob = patternBytes(16 << 20)
        let s = try server { c in try? c.send(blob) }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        _ = await waitFor(15) { snap(ch).paused }
        XCTAssertTrue(snap(ch).paused)
        let t0 = ContinuousClock.now
        try await withTimeout(2) { await ch.close() }
        print("NR25-METRIC flow_close_while_paused=\(ContinuousClock.now - t0)")
        XCTAssertEqual(liveChannels(session), 0)
        let got = try await withTimeout(5) { try await self.drain(ch, ack: false) }
        XCTAssertLessThanOrEqual(got.count, Self.high + Self.chunk)
        let echo = try await session.exec("echo ok")
        let out = try await StreamReader(echo.stdout).readToEnd()
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "ok\n")
        await session.close()
    }

    func testEveryChannelPausedForTwoSecondsDoesNotSpin() async throws {
        let blob = patternBytes(4 << 20)
        let s = try server { c in while (try? c.send(blob)) != nil {} }
        let session = try await loggedIn()
        let a = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        let b = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        _ = await waitFor(5) { snap(a).paused && snap(b).paused }
        var last = -1
        for _ in 0..<50 {
            let r = session.core.queue.sync { session.core.counter.received }
            if r == last { break }
            last = r
            try await Task.sleep(nanoseconds: 300_000_000)
        }
        let p0 = snap(a).readPasses + snap(b).readPasses
        let cpu0 = processCPUSeconds()
        try await Task.sleep(nanoseconds: 2_000_000_000)
        let passes = snap(a).readPasses + snap(b).readPasses - p0
        let cpu = processCPUSeconds() - cpu0
        print("NR25-METRIC paused_2s_read_passes=\(passes) cpu_s=\(String(format: "%.3f", cpu))")
        XCTAssertTrue(snap(a).paused && snap(b).paused)
        XCTAssertLessThanOrEqual(passes, 5, "paused channels were pumped \(passes) times in 2 s")
        XCTAssertLessThan(cpu, 0.5)
        await session.close()
    }

    func testSessionDropWhilePausedIsNoticedWithinOneSecond() async throws {
        let blob = patternBytes(16 << 20)
        let s = try server { c in try? c.send(blob) }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        _ = await waitFor(15) { snap(ch).paused }
        sshd.killServer()
        let noticed = await waitFor(3) { !snap(ch).isOpen }
        print("NR25-METRIC paused_session_drop_noticed=\(String(describing: noticed))")
        let t = try XCTUnwrap(noticed, "a paused channel never noticed the dropped session")
        XCTAssertLessThanOrEqual(t, .seconds(1))
        await session.close()
    }

    func testUploadCompletesWhileTheDownloadSideIsPaused() async throws {
        let size = 8 << 20
        let box = ResultBox()
        let s = try server { c in
            let sender = Thread { while (try? c.send(patternBytes(256 << 10))) != nil {} }
            sender.start()
            var all = Data()
            while all.count < size, let d = try? c.recvSome() { all.append(d) }
            box.set(sha256Hex(all) + " \(all.count)")
            c.shutdownWrite()
        }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port, options: flowed)
        _ = await waitFor(15) { snap(ch).paused }
        let payload = randomBytes(size)
        try await withTimeout(30) {
            for off in stride(from: 0, to: size, by: 256 << 10) {
                try await ch.write(payload.subdata(in: off..<min(off + (256 << 10), size)))
            }
        }
        let got = await waitFor(10) { box.get() != nil }
        XCTAssertNotNil(got)
        XCTAssertEqual(box.get(), sha256Hex(payload) + " \(size)")
        XCTAssertTrue(snap(ch).paused, "the download side should still be paused")
        await session.close()
    }

    func testDefaultChannelIsNeverPaused() async throws {
        let blob = patternBytes(4 << 20)
        let s = try server { c in try? c.send(blob) }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port)
        try await Task.sleep(nanoseconds: 500_000_000)
        let st = snap(ch)
        XCTAssertFalse(st.paused)
        XCTAssertEqual(st.buffered, 0, "default channels do not count buffered bytes")
        let got = try await withTimeout(30) { try await self.drain(ch, ack: false) }
        XCTAssertEqual(got.count, 4 << 20)
        await session.close()
    }

    func testTargetHalfCloseStillLetsTheClientSend() async throws {
        let box = ResultBox()
        let s = try server { c in
            try? c.send("hello")
            c.shutdownWrite()
            box.set(String(decoding: (try? c.recvToEnd()) ?? Data(), as: UTF8.self))
        }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(
            host: "127.0.0.1", port: s.port, options: ChannelOptions(keepOpenAfterReadEnd: true))
        let first = try await withTimeout(10) { try await self.drain(ch, ack: false) }
        XCTAssertEqual(String(decoding: first, as: UTF8.self), "hello")
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertTrue(snap(ch).isOpen, "channel closed after the remote EOF")
        try await ch.write("after-eof")
        try await ch.sendEOF()
        _ = await waitFor(5) { box.get() != nil }
        XCTAssertEqual(box.get(), "after-eof")
        await session.close()
    }

    func testDefaultChannelStillClosesAfterRemoteEOF() async throws {
        let s = try server { c in try? c.send("x"); c.shutdownWrite(); _ = try? c.recvToEnd() }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(host: "127.0.0.1", port: s.port)
        _ = try await withTimeout(10) { try await self.drain(ch, ack: false) }
        let closed = await waitFor(5) { !snap(ch).isOpen }
        XCTAssertNotNil(closed, "default channel kept open after EOF")
        await session.close()
    }

    func testForwardCloseSendsCloseAndFreesTheChannel() async throws {
        let s = try server { c in try? c.send("x"); c.shutdownWrite(); _ = try? c.recvToEnd() }
        let session = try await loggedIn()
        let ch = try await session.openDirectTCPIP(
            host: "127.0.0.1", port: s.port, options: ChannelOptions(keepOpenAfterReadEnd: true))
        _ = try await withTimeout(10) { try await self.drain(ch, ack: false) }
        XCTAssertEqual(liveChannels(session), 1)
        try await withTimeout(5) { await ch.close() }
        XCTAssertEqual(liveChannels(session), 0)
        let seen = await waitFor(5) { self.sshd.events().contains("direct-tcpip-closed port=\(s.port)") }
        XCTAssertNotNil(seen, "server never saw the channel close: \(sshd.events())")
        await session.close()
    }

    func testPeerCloseWithoutEOFIsReported() async throws {
        let session = try await loggedIn()
        let fired = ResultBox()
        let ch = try await session.openDirectTCPIP(
            host: "127.0.0.1", port: 9,
            options: ChannelOptions(keepOpenAfterReadEnd: true, onRemoteClose: { fired.set("closed") }))
        let got = try await withTimeout(10) { try await self.drain(ch, ack: false) }
        XCTAssertEqual(String(decoding: got, as: UTF8.self), "bye")
        let t = await waitFor(1) { fired.get() != nil }
        XCTAssertNotNil(t, "peer CLOSE not reported")
        await ch.close()
        XCTAssertEqual(liveChannels(session), 0)
        await session.close()
    }
}

final class ByteCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    private var ended = false
    func add(_ n: Int) { lock.withLock { count += n } }
    func finish() { lock.withLock { ended = true } }
    var total: Int { lock.withLock { count } }
    var finished: Bool { lock.withLock { ended } }
}

final class ResultBox: @unchecked Sendable {
    private let lock = NSLock()
    private var value: String?
    func set(_ v: String) { lock.withLock { value = v } }
    func get() -> String? { lock.withLock { value } }
}

func processCPUSeconds() -> Double {
    var u = rusage()
    getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6
        + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
}
#endif
