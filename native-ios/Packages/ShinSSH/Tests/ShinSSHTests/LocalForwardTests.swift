import Darwin
import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

/// Polls `cond` every 5 ms up to `seconds`; returns the elapsed time when it held.
func waitUntil(_ seconds: Double, _ cond: () -> Bool) async -> Duration? {
    let t0 = ContinuousClock.now
    while ContinuousClock.now - t0 < .seconds(seconds) {
        if cond() { return ContinuousClock.now - t0 }
        try? await Task.sleep(nanoseconds: 5_000_000)
    }
    return cond() ? ContinuousClock.now - t0 : nil
}

/// Whether a TCP connect to `host:port` is refused (or otherwise fails).
func connectFails(_ host: String = "127.0.0.1", port: UInt16) async -> Bool {
    (try? await blocking { try TCPConn.connect(host, port: port) }.close()) == nil
}

/// NR-25: `SSHSession.openLocalForward` against the loopback sshd and a
/// loopback HTTP fixture (port of t/web_preview_tunnel, real-SSH cases).
final class LocalForwardTests: ShinSSHTestCase {
    private var sshd: TestSSHD!
    private var servers: [LoopbackTCPServer] = []
    private var http: LoopbackTCPServer!

    override func setUpWithError() throws {
        sshd = try TestSSHD(options: .init(tcpipClosePort: 9))
        http = try server { HTTPFixture.serve($0) }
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

    private func config(_ s: TestSSHD) -> SSHConfiguration {
        SSHConfiguration(host: "127.0.0.1", port: s.port, connectTimeout: .seconds(10), keepaliveInterval: nil)
    }

    private func loggedIn(_ s: TestSSHD? = nil) async throws -> SSHSession {
        let d = s ?? sshd!
        let session = SSHSession(configuration: config(d))
        let fp = d.hostFingerprint
        let key = d.clientKey
        try await withTimeout(60) {
            try await session.connect { $0.sha256Fingerprint == fp }
            try await session.authenticate(username: TestSSHD.user, privateKey: key)
        }
        return session
    }

    private func liveChannels(_ s: SSHSession) -> Int {
        s.core.queue.sync { s.core.channels.count }
    }

    private func gets(_ n: Int, port: UInt16, path: String = "/demo?a=b") async throws -> [HTTPResponse] {
        try await withThrowingTaskGroup(of: HTTPResponse.self) { group in
            for _ in 0..<n {
                group.addTask {
                    try await blocking { try httpRequest(port: port, "GET \(path) HTTP/1.1\r\nHost: localhost\r\n\r\n") }
                }
            }
            var out: [HTTPResponse] = []
            for try await r in group { out.append(r) }
            return out
        }
    }

    func testEightConcurrentGetsAllReturn200WithIntactBodies() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let rs = try await withTimeout(30) { try await self.gets(8, port: fwd.localPort) }
        XCTAssertEqual(rs.map(\.status), Array(repeating: 200, count: 8))
        XCTAssertEqual(Set(rs.map { String(decoding: $0.body, as: UTF8.self) }), ["preview:/demo?a=b"])
        await fwd.close()
        XCTAssertEqual(liveChannels(session), 0)
        await session.close()
    }

    func testEightMiBUploadKeepsSHA256() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let payload = randomBytes(8 << 20)
        let port = fwd.localPort
        let r = try await withTimeout(60) {
            try await blocking {
                try httpRequest(port: port, "POST /upload HTTP/1.1\r\nHost: localhost\r\nContent-Length: \(payload.count)\r\n\r\n",
                                body: payload)
            }
        }
        XCTAssertEqual(r.status, 200)
        XCTAssertEqual(String(decoding: r.body, as: UTF8.self), "\(payload.count) \(sha256Hex(payload))")
        await fwd.close()
        await session.close()
    }

    func testEightMiBDownloadKeepsSHA256() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let port = fwd.localPort
        let n = 8 << 20
        let r = try await withTimeout(60) {
            try await blocking { try httpRequest(port: port, "GET /download?n=\(n) HTTP/1.1\r\nHost: x\r\n\r\n") }
        }
        XCTAssertEqual(r.status, 200)
        XCTAssertEqual(r.body.count, n)
        XCTAssertEqual(sha256Hex(r.body), sha256Hex(patternBytes(n)))
        await fwd.close()
        await session.close()
    }

    func testListenerAcceptsOnLoopbackOnly() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let other = try XCTUnwrap(nonLoopbackIPv4(), "no non-loopback IPv4 interface on this host")
        let refused = await connectFails(other, port: fwd.localPort)
        XCTAssertTrue(refused, "the forward accepted a connection on \(other)")
        let r = try await gets(1, port: fwd.localPort)
        XCTAssertEqual(r.first?.status, 200)
        await fwd.close()
        await session.close()
    }

    func testCloseTwiceIsFine() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        await fwd.close()
        await fwd.close()
        XCTAssertTrue(fwd.isClosed)
        let ch = try await session.exec("echo ok")
        let out = try await StreamReader(ch.stdout).readToEnd()
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "ok\n")
        await session.close()
    }

    func testPortRefusesConnectionsAfterClose() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let port = fwd.localPort
        _ = try await gets(1, port: port)
        await fwd.close()
        let refused = await connectFails(port: port)
        XCTAssertTrue(refused)
        await session.close()
    }

    func testOwnerSessionCloseClosesTheListenerWithinOneSecond() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let port = fwd.localPort
        let t0 = ContinuousClock.now
        await session.close()
        try await withTimeout(1) { await fwd.waitUntilClosed() }
        let elapsed = ContinuousClock.now - t0
        print("NR25-METRIC owner_close_to_listener_closed=\(elapsed)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
        let refused = await connectFails(port: port)
        XCTAssertTrue(refused)
    }

    func testServerDeathIsReportedThenClosesTheListenerWithinOneSecond() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let t0 = ContinuousClock.now
        sshd.killServer()
        try await withTimeout(1) { await fwd.waitUntilClosed() }
        let elapsed = ContinuousClock.now - t0
        print("NR25-METRIC server_death_to_listener_closed=\(elapsed)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
        var errors: [Error] = []
        for await e in fwd.errors { errors.append(e) }
        XCTAssertEqual(errors.count, 1, "\(errors)")
        XCTAssertEqual((errors.first as? SSHError)?.kind, .network, "\(errors)")
        let refused = await connectFails(port: fwd.localPort)
        XCTAssertTrue(refused)
    }

    func testDroppedSessionWithEveryConnectionPausedClosesTheListenerWithinOneSecond() async throws {
        let blob = patternBytes(4 << 20)
        let flood = try server { c in while (try? c.send(blob)) != nil {} }
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: flood.port)
        let a = try await blocking { try TCPConn.connect(port: fwd.localPort) }
        let b = try await blocking { try TCPConn.connect(port: fwd.localPort) }
        defer { a.close(); b.close() }
        let paused = await waitUntil(10) {
            session.core.queue.sync { session.core.channels.allSatisfy { $0.flowSnapshot.paused } && session.core.channels.count == 2 }
        }
        XCTAssertNotNil(paused, "channels never paused")
        let t0 = ContinuousClock.now
        sshd.killServer()
        try await withTimeout(1) { await fwd.waitUntilClosed() }
        let elapsed = ContinuousClock.now - t0
        print("NR25-METRIC paused_forward_drop_to_listener_closed=\(elapsed)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(1))
    }

    func testChannelStillOpeningAtCloseIsDestroyedWithoutLeak() async throws {
        sshd.stop()
        sshd = try TestSSHD(options: .init(tcpipDelayMs: 500))
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let client = try await blocking { try TCPConn.connect(port: fwd.localPort) }
        defer { client.close() }
        try await blocking { try client.send("GET / HTTP/1.1\r\n\r\n") }
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(fwd.liveConnectionCount, 1)
        let t0 = ContinuousClock.now
        try await withTimeout(1) { await fwd.close() }
        print("NR25-METRIC close_with_opening_channel=\(ContinuousClock.now - t0)")
        let destroyed = await waitUntil(3) { fwd.lateDestroyedCount == 1 }
        XCTAssertNotNil(destroyed, "late channel was not destroyed")
        let freed = await waitUntil(2) { self.liveChannels(session) == 0 }
        XCTAssertNotNil(freed, "leaked channels: \(liveChannels(session))")
        let closedOnServer = await waitUntil(3) {
            self.sshd.events().contains("direct-tcpip-closed port=\(self.http.port)")
        }
        XCTAssertNotNil(closedOnServer, "\(sshd.events())")
        await session.close()
    }

    func testFailedProbeClosesTheDedicatedOwner() async throws {
        let session = try await loggedIn()
        let closed = try SilentListener()
        let port = closed.port
        closed.close()
        do {
            _ = try await session.openLocalForward(remotePort: port, probe: true, ownsSession: true)
            XCTFail("probe to a closed port succeeded")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .channel, "\(e)")
        }
        let failure = session.core.queue.sync { session.core.failure }
        XCTAssertNotNil(failure, "the dedicated owner session is still open")
        let authed = await session.isAuthenticated
        XCTAssertFalse(authed)
    }

    func testFailedProbeKeepsASharedSession() async throws {
        let session = try await loggedIn()
        let closed = try SilentListener()
        let port = closed.port
        closed.close()
        do {
            _ = try await session.openLocalForward(remotePort: port, probe: true)
            XCTFail("probe to a closed port succeeded")
        } catch {}
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        await session.close()
    }

    func testClientHalfCloseReachesTheTargetAndTheReplyStillArrives() async throws {
        let echo = try server { c in
            let all = (try? c.recvToEnd()) ?? Data()
            try? c.send(Data("got:".utf8) + all)
        }
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: echo.port)
        let port = fwd.localPort
        let reply = try await withTimeout(10) {
            try await blocking { () -> Data in
                let c = try TCPConn.connect(port: port)
                defer { c.close() }
                try c.send("ping")
                c.shutdownWrite()
                return try c.recvToEnd()
            }
        }
        XCTAssertEqual(String(decoding: reply, as: UTF8.self), "got:ping")
        await fwd.close()
        await session.close()
    }

    func testTargetHalfCloseReachesTheClientWhichCanStillSend() async throws {
        let box = ResultBox()
        let target = try server { c in
            try? c.send("hello")
            c.shutdownWrite()
            box.set(String(decoding: (try? c.recvToEnd()) ?? Data(), as: UTF8.self))
        }
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: target.port)
        let port = fwd.localPort
        let first = try await withTimeout(10) {
            try await blocking { () -> String in
                let c = try TCPConn.connect(port: port)
                defer { c.close() }
                let got = try c.recvToEnd()
                try c.send("after-eof")
                c.shutdownWrite()
                c.setTimeout(5)
                _ = try? c.recvSome()
                return String(decoding: got, as: UTF8.self)
            }
        }
        XCTAssertEqual(first, "hello")
        let got = await waitUntil(5) { box.get() != nil }
        XCTAssertNotNil(got)
        XCTAssertEqual(box.get(), "after-eof")
        await fwd.close()
        await session.close()
    }

    func testPeerCloseWithoutEOFClosesTheLocalSocket() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: 9)
        let c = try await blocking { try TCPConn.connect(port: fwd.localPort) }
        defer { c.close() }
        c.setTimeout(3)
        let data = try await withTimeout(5) { try await blocking { try c.recvToEnd() } }
        XCTAssertEqual(String(decoding: data, as: UTF8.self), "bye")
        let freed = await waitUntil(2) { fwd.liveConnectionCount == 0 && self.liveChannels(session) == 0 }
        XCTAssertNotNil(freed, "connection not torn down after the peer's CLOSE")
        let writeFailed = try await blocking { () -> Bool in
            for _ in 0..<20 {
                if (try? c.send(Data(repeating: 0, count: 1 << 16))) == nil { return true }
                usleep(10_000)
            }
            return false
        }
        XCTAssertTrue(writeFailed, "local socket still accepts writes after the peer's CLOSE")
        await fwd.close()
        await session.close()
    }

    func testIdleClientNeverClosingIsReapedWhenTheOwnerCloses() async throws {
        let idle = try server { c in _ = try? c.recvToEnd() }
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: idle.port)
        let c = try await blocking { try TCPConn.connect(port: fwd.localPort) }
        defer { c.close() }
        let open = await waitUntil(5) { self.liveChannels(session) == 1 }
        XCTAssertNotNil(open)
        await session.close()
        try await withTimeout(1) { await fwd.waitUntilClosed() }
        XCTAssertEqual(fwd.liveConnectionCount, 0)
        XCTAssertEqual(liveChannels(session), 0)
        c.setTimeout(2)
        let end = try await blocking { try c.recvSome() }
        XCTAssertNil(end)
    }

    func testEightGetsThroughOneJumpHost() async throws {
        let hopB = try TestSSHD()
        defer { hopB.stop() }
        let a = try await loggedIn()
        let tunnel = try await a.openDirectTCPIP(host: "127.0.0.1", port: hopB.port)
        let b = SSHSession(configuration: config(hopB), tunnel: tunnel)
        let fp = hopB.hostFingerprint
        try await b.connect { $0.sha256Fingerprint == fp }
        try await b.authenticate(username: TestSSHD.user, privateKey: hopB.clientKey)
        let fwd = try await b.openLocalForward(remotePort: http.port, probe: true)
        let rs = try await withTimeout(30) { try await self.gets(8, port: fwd.localPort) }
        XCTAssertEqual(rs.map(\.status), Array(repeating: 200, count: 8))
        XCTAssertEqual(Set(rs.map { String(decoding: $0.body, as: UTF8.self) }), ["preview:/demo?a=b"])
        XCTAssertTrue(hopB.events().contains("direct-tcpip host=127.0.0.1 port=\(http.port) ok=true"))
        XCTAssertFalse(sshd.events().contains("direct-tcpip host=127.0.0.1 port=\(http.port) ok=true"),
                       "the target was opened from the jump host, not the final host")
        let t0 = ContinuousClock.now
        await a.close()
        try await withTimeout(2) { await fwd.waitUntilClosed() }
        print("NR25-METRIC jump_close_to_listener_closed=\(ContinuousClock.now - t0)")
        await b.close()
    }

    func testLoopbackOnlyTunnelServesConcurrentHTTPRequests() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let rs = try await withTimeout(30) { try await self.gets(12, port: fwd.localPort) }
        XCTAssertEqual(rs.map { String(decoding: $0.body, as: UTF8.self) },
                       Array(repeating: "preview:/demo?a=b", count: 12))
        await fwd.close()
        await session.close()
    }

    func testLargeUploadStreamsWithoutTruncation() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let port = fwd.localPort
        let chunk = Data(repeating: 0, count: 16384)
        let total = chunk.count * 128
        let r = try await withTimeout(30) {
            try await blocking { () -> HTTPResponse in
                let c = try TCPConn.connect(port: port)
                defer { c.close() }
                try c.send("POST /upload HTTP/1.1\r\nHost: x\r\nContent-Length: \(total)\r\n\r\n")
                for _ in 0..<128 { try c.send(chunk) }
                return try parseHTTP(try c.recvToEnd())
            }
        }
        XCTAssertTrue(String(decoding: r.body, as: UTF8.self).hasPrefix("\(total) "))
        await fwd.close()
        await session.close()
    }

    func testWebSocketUpgradeAndFramesPassThroughByteForByte() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let port = fwd.localPort
        let frame = Data([0x81, 0x8a, 1, 2, 3, 4]) + Data("hmr-update".utf8.enumerated().map { $0.element ^ UInt8($0.offset % 4 + 1) })
        let echoed = try await withTimeout(10) {
            try await blocking { () -> (String, Data) in
                let c = try TCPConn.connect(port: port)
                defer { c.close() }
                try c.send("GET /ws HTTP/1.1\r\nHost: x\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n")
                let head = String(decoding: try c.recv(through: "\r\n\r\n"), as: UTF8.self)
                try c.send(frame)
                return (head, try c.recv(exactly: frame.count))
            }
        }
        XCTAssertTrue(echoed.0.hasPrefix("HTTP/1.1 101 "), echoed.0)
        XCTAssertEqual(echoed.1, frame)
        await fwd.close()
        await session.close()
    }

    func testCloseIsIdempotentAndClosesListenerAndDedicatedOwner() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port, ownsSession: true)
        let port = fwd.localPort
        async let one: Void = fwd.close()
        async let two: Void = fwd.close()
        _ = await (one, two)
        await fwd.waitUntilClosed()
        XCTAssertTrue(fwd.isClosed)
        let authed = await session.isAuthenticated
        XCTAssertFalse(authed, "the dedicated owner is still open")
        let refused = await connectFails(port: port)
        XCTAssertTrue(refused)
    }

    func testVideoByteRangesAndSeekOffsetsSurviveTheTunnel() async throws {
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: http.port)
        let port = fwd.localPort
        for start in [0, 200_000, 4096, 250_000, 0] {
            let r = try await withTimeout(10) {
                try await blocking {
                    try httpRequest(port: port, "GET /video HTTP/1.1\r\nHost: x\r\nRange: bytes=\(start)-\(start + 1023)\r\n\r\n")
                }
            }
            XCTAssertEqual(r.status, 206)
            XCTAssertEqual(r.headers["content-range"], "bytes \(start)-\(start + 1023)/\(HTTPFixture.videoSize)")
            XCTAssertEqual(r.body, patternBytes(1024, offset: start))
        }
        await fwd.close()
        await session.close()
    }

    func testThroughputAtLeastFiftyMiBPerSecond() async throws {
        try perfBudgetGate()
        let blob = patternBytes(4 << 20)
        let size = 128 << 20
        let source = try server { c in
            for _ in 0..<(size / blob.count) { if (try? c.send(blob)) == nil { return } }
        }
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: source.port)
        let port = fwd.localPort
        let (bytes, seconds) = try await withTimeout(60) {
            try await blocking { () -> (Int, Double) in
                let c = try TCPConn.connect(port: port)
                defer { c.close() }
                let t0 = DispatchTime.now()
                var n = 0
                while let d = try c.recvSome(1 << 20) { n += d.count }
                return (n, Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e9)
            }
        }
        let mibps = Double(bytes) / 1_048_576 / seconds
        print("PERF_BUDGET shinssh-forward-throughput budget=50 forward_download_mib_s=\(String(format: "%.1f", mibps)) bytes=\(bytes) s=\(String(format: "%.3f", seconds))")
        XCTAssertEqual(bytes, size)
        XCTAssertGreaterThanOrEqual(mibps, 50)
        await fwd.close()
        await session.close()
    }

    func testConnectionSetupP95AtMostTwentyMilliseconds() async throws {
        try perfBudgetGate()
        let hello = try server { c in try? c.send("!"); _ = try? c.recvToEnd() }
        let session = try await loggedIn()
        let fwd = try await session.openLocalForward(remotePort: hello.port)
        let port = fwd.localPort
        var samples: [Double] = []
        for _ in 0..<60 {
            let ms = try await withTimeout(5) {
                try await blocking { () -> Double in
                    let t0 = DispatchTime.now()
                    let c = try TCPConn.connect(port: port)
                    defer { c.close() }
                    _ = try c.recv(exactly: 1)
                    return Double(DispatchTime.now().uptimeNanoseconds - t0.uptimeNanoseconds) / 1e6
                }
            }
            samples.append(ms)
        }
        let sorted = Array(samples.dropFirst(10)).sorted()
        let p95 = sorted[Int(Double(sorted.count - 1) * 0.95)]
        print("PERF_BUDGET shinssh-forward-setup-p95 budget=20 forward_setup_p95_ms=\(String(format: "%.2f", p95)) median_ms=\(String(format: "%.2f", sorted[sorted.count / 2])) n=\(sorted.count)")
        XCTAssertLessThanOrEqual(p95, 20)
        await fwd.close()
        await session.close()
    }
}

/// The first up, non-loopback IPv4 address of this host.
func nonLoopbackIPv4() -> String? {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return nil }
    defer { freeifaddrs(list) }
    var p = list
    while let cur = p {
        defer { p = cur.pointee.ifa_next }
        guard let sa = cur.pointee.ifa_addr, sa.pointee.sa_family == sa_family_t(AF_INET),
              cur.pointee.ifa_flags & UInt32(IFF_UP) != 0, cur.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0 else { continue }
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
        return String(cString: host)
    }
    return nil
}
#endif
