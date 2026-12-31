import Darwin
import Foundation
@testable import ShinSSH
import XCTest

// Host-only: these start processes (sshd, go, ssh-keygen), which iOS lacks.
#if os(macOS)

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

/// SP-05 done criteria against a throwaway loopback sshd (TestSSHD).
final class SSHSessionTests: ShinSSHTestCase {
    private var sshd: TestSSHD!

    override func setUpWithError() throws {
        sshd = try TestSSHD()
    }

    override func tearDown() {
        sshd?.stop()
        sshd = nil
    }

    private func config(keepalive: Duration? = nil) -> SSHConfiguration {
        SSHConfiguration(host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10), keepaliveInterval: keepalive)
    }

    /// Connects, pinning the host key to the one the server printed.
    private func connected(keepalive: Duration? = nil) async throws -> SSHSession {
        let session = SSHSession(configuration: config(keepalive: keepalive))
        let expected = sshd.hostFingerprint
        try await session.connect { $0.sha256Fingerprint == expected }
        return session
    }

    private func loggedIn(keepalive: Duration? = nil) async throws -> SSHSession {
        let session = try await connected(keepalive: keepalive)
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        return session
    }

    private func collect(_ stream: AsyncThrowingStream<Data, Error>) async throws -> Data {
        var all = Data()
        for try await chunk in stream { all.append(chunk) }
        return all
    }

    /// The channels the session still holds (engine side).
    private func liveChannels(_ session: SSHSession) -> Int {
        session.core.queue.sync { session.core.channels.count }
    }

    /// Polls `cond` every 10 ms up to `seconds`; the elapsed time when it held, else nil.
    private func waitUntil(_ seconds: Double, _ cond: @escaping () -> Bool) async -> Duration? {
        let start = ContinuousClock.now
        while ContinuousClock.now - start < .seconds(seconds) {
            if cond() { return ContinuousClock.now - start }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        return cond() ? ContinuousClock.now - start : nil
    }

    private func intOption(_ fd: Int32, _ level: Int32, _ name: Int32) -> Int32? {
        var value: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, level, name, &value, &size) == 0 else { return nil }
        return value
    }

    // MARK: - Authentication

    func testPasswordLoginSucceeds() async throws {
        let session = try await connected()
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        XCTAssertTrue(sshd.events().contains("auth password user=example ok=true"))
        await session.close()
    }

    func testEd25519LoginSucceeds() async throws {
        let session = try await connected()
        try await session.authenticate(username: TestSSHD.user, privateKey: sshd.clientKey)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        XCTAssertTrue(sshd.events().contains("auth publickey user=example type=ssh-ed25519 ok=true"))
        await session.close()
    }

    func testWrongPasswordIsRejectedAsAuthenticationFailure() async throws {
        let session = try await connected()
        do {
            try await session.authenticate(username: TestSSHD.user, password: "wrong-password")
            XCTFail("wrong password accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
        }
        // The session stays usable for another attempt.
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        await session.close()
    }

    func testUnauthorizedKeyIsRejectedAsAuthenticationFailure() async throws {
        let session = try await connected()
        do {
            try await session.authenticate(username: TestSSHD.user, privateKey: sshd.otherKey)
            XCTFail("unauthorized key accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .authentication, "\(e)")
        }
        await session.close()
    }

    func testAuthenticationMethodsListsPasswordAndPublicKey() async throws {
        let session = try await connected()
        let methods = try await session.authenticationMethods(username: TestSSHD.user)
        XCTAssertTrue(methods.contains("password"), "\(methods)")
        XCTAssertTrue(methods.contains("publickey"), "\(methods)")
        await session.close()
    }

    // MARK: - Host key

    func testHostKeyCallbackSeesServerKeyBeforeAuth() async throws {
        let session = SSHSession(configuration: config())
        let seen = Locked<SSHHostKey?>(nil)
        let key = try await session.connect { key in
            seen.set(key)
            return true
        }
        XCTAssertEqual(key.algorithm, "ssh-ed25519")
        XCTAssertEqual(key.sha256Fingerprint, sshd.hostFingerprint)
        XCTAssertEqual(seen.get(), key)
        XCTAssertTrue(sshd.events().filter { $0.hasPrefix("auth") }.isEmpty)
        await session.close()
    }

    func testHostKeyMismatchIsRejectedBeforeCredentials() async throws {
        let session = SSHSession(configuration: config())
        let pinned = "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"
        do {
            try await session.connect { $0.sha256Fingerprint == pinned }
            XCTFail("mismatched host key accepted")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .hostKey, "\(e)")
            guard case let .hostKeyRejected(key) = e else { return XCTFail("\(e)") }
            XCTAssertEqual(key.sha256Fingerprint, sshd.hostFingerprint)
        }
        // No credential ever reached the server, and the session is dead.
        XCTAssertTrue(sshd.events().filter { $0.hasPrefix("auth") }.isEmpty)
        do {
            try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
            XCTFail("session usable after host key rejection")
        } catch {}
        XCTAssertTrue(sshd.events().filter { $0.hasPrefix("auth") }.isEmpty)
    }

    // MARK: - PTY

    func testPTYEchoRoundTripsOneMiBByteExact() async throws {
        let session = try await loggedIn()
        let channel = try await session.openShell(pty: SSHPTYRequest(term: "xterm-256color", columns: 80, rows: 24))
        let size = 1 << 20
        var payload = Data(count: size)
        payload.withUnsafeMutableBytes { raw in
            var rng = SystemRandomNumberGenerator()
            for i in 0..<size { raw[i] = UInt8.random(in: 0...255, using: &rng) }
        }
        let sent = payload

        let received = try await withTimeout(60) {
            var it = channel.stdout.makeAsyncIterator()
            var buf = Data()
            // Raw, no echo, then cat: whatever we send comes back verbatim.
            // 'RE''ADY' keeps the marker out of the echoed command line.
            try await channel.write("stty raw -echo; printf 'RE''ADY\\n'; exec cat\n")
            let marker = Data("READY\n".utf8)
            while buf.range(of: marker) == nil {
                guard let chunk = try await it.next() else { throw SSHError.closed }
                buf.append(chunk)
            }
            buf = Data(buf[buf.range(of: marker)!.upperBound...])

            let writer = Task {
                var off = 0
                while off < sent.count {
                    let end = min(off + 16 * 1024, sent.count)
                    try await channel.write(sent.subdata(in: off..<end))
                    off = end
                }
            }
            while buf.count < size {
                guard let chunk = try await it.next() else { break }
                buf.append(chunk)
            }
            try await writer.value
            return buf
        }
        XCTAssertEqual(received.count, size)
        XCTAssertTrue(received == sent, "echoed bytes differ from sent bytes")
        await session.close()
    }

    func testResizeIsSeenByStty() async throws {
        let session = try await loggedIn()
        let channel = try await session.openShell(pty: SSHPTYRequest(columns: 80, rows: 24))
        let output = try await withTimeout(20) { () -> (String, String) in
            var it = channel.stdout.makeAsyncIterator()
            func readUntil(_ needle: String) async throws -> String {
                var text = ""
                while !text.contains(needle) {
                    guard let chunk = try await it.next() else { throw SSHError.closed }
                    text += String(decoding: chunk, as: UTF8.self)
                }
                return text
            }
            try await channel.write("stty size; printf 'DO''NE1\\n'\n")
            let before = try await readUntil("DONE1")
            try await channel.resize(columns: 132, rows: 43)
            // window-change and data travel separately inside the server;
            // the short sleep lets the server apply TIOCSWINSZ first.
            try await channel.write("sleep 0.3; stty size; printf 'DO''NE2\\n'\n")
            let after = try await readUntil("DONE2")
            return (before, after)
        }
        XCTAssertTrue(output.0.contains("24 80"), output.0)
        XCTAssertTrue(output.1.contains("43 132"), output.1)
        XCTAssertTrue(sshd.events().contains("window-change cols=132 rows=43"))
        await session.close()
    }

    // MARK: - exec

    func testExecReportsExitCodeAndSeparateStderr() async throws {
        let session = try await loggedIn()
        let channel = try await session.exec("printf out-text; printf err-text >&2; exit 3")
        async let out = collect(channel.stdout)
        async let err = collect(channel.stderr)
        let (o, e) = try await (out, err)
        let status = try await channel.exitStatus()
        XCTAssertEqual(String(decoding: o, as: UTF8.self), "out-text")
        XCTAssertEqual(String(decoding: e, as: UTF8.self), "err-text")
        XCTAssertEqual(status, 3)
        await session.close()
    }

    /// M67: stderr written after stdout is closed, and read only after the
    /// stdout stream has ended, is still delivered.
    func testStderrAfterStdoutEndsIsNotDropped() async throws {
        let session = try await loggedIn()
        let channel = try await session.exec("printf early; exec 1>&-; sleep 0.3; printf 'Permission denied (publickey)' >&2; exit 255")
        let o = try await collect(channel.stdout)
        let e = try await collect(channel.stderr)
        let status = try await channel.exitStatus()
        XCTAssertEqual(String(decoding: o, as: UTF8.self), "early")
        XCTAssertEqual(String(decoding: e, as: UTF8.self), "Permission denied (publickey)")
        XCTAssertEqual(status, 255)
        await session.close()
    }

    /// M67's other order: a normal close with no output ends both streams.
    func testExecWithoutOutputEndsBothStreams() async throws {
        let session = try await loggedIn()
        let channel = try await session.exec("true")
        let (o, e, status) = try await withTimeout(10) {
            let o = try await self.collect(channel.stdout)
            let e = try await self.collect(channel.stderr)
            return (o, e, try await channel.exitStatus())
        }
        XCTAssertTrue(o.isEmpty)
        XCTAssertTrue(e.isEmpty)
        XCTAssertEqual(status, 0)
        await session.close()
    }

    func testStdinEOFEndsRemoteRead() async throws {
        let session = try await loggedIn()
        let channel = try await session.exec("wc -c | tr -d ' '")
        try await channel.write(Data(repeating: 0x41, count: 100_000))
        try await channel.sendEOF()
        let o = try await withTimeout(10) { try await self.collect(channel.stdout) }
        XCTAssertEqual(String(decoding: o, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines), "100000")
        let status = try await channel.exitStatus()
        XCTAssertEqual(status, 0)
        await session.close()
    }

    func testTwoChannelsRunConcurrentlyOnOneSession() async throws {
        try perfBudgetGate()
        let session = try await loggedIn()
        async let a = session.exec("printf a1; sleep 0.3; printf a2")
        async let b = session.exec("printf b1; sleep 0.3; printf b2")
        let (ca, cb) = try await (a, b)
        async let oa = collect(ca.stdout)
        async let ob = collect(cb.stdout)
        let start = ContinuousClock.now
        let (ra, rb) = try await (oa, ob)
        XCTAssertEqual(String(decoding: ra, as: UTF8.self), "a1a2")
        XCTAssertEqual(String(decoding: rb, as: UTF8.self), "b1b2")
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(550), "channels ran one after the other")
        await session.close()
    }

    // MARK: - Keepalive, close

    func testKeepaliveSendsGlobalRequests() async throws {
        let session = try await loggedIn(keepalive: .seconds(1))
        // libssh2 counts keepalive time in whole seconds, so with a 1 s
        // interval two requests take between ~1 and ~3 s; poll up to 5 s.
        let deadline = ContinuousClock.now + .seconds(5)
        var count = 0
        while ContinuousClock.now < deadline {
            count = sshd.events().filter { $0 == "global keepalive@libssh2.org" }.count
            if count >= 2 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertGreaterThanOrEqual(count, 2, "\(sshd.events())")
        // The session still works afterwards.
        let ch = try await session.exec("printf ok")
        let o = try await collect(ch.stdout)
        XCTAssertEqual(String(decoding: o, as: UTF8.self), "ok")
        await session.close()
    }

    // MARK: - #860 zombie session: OS and libssh2 keepalive

    /// #860: the live TCP socket must carry OS keepalive, so a NAT-dropped or Wi-Fi→5G half-open connection is
    /// torn down in ~30 s even while the app stays in the foreground with nothing to read.
    func testConnectedSocketEnablesTCPKeepalive() async throws {
        let session = try await connected()
        let fd = session.core.queue.sync { session.core.fd }
        XCTAssertGreaterThanOrEqual(fd, 0)
        // Darwin returns 0 when off and the constant `SO_KEEPALIVE` (8) when on (never 1, as Linux does).
        XCTAssertNotEqual(intOption(fd, SOL_SOCKET, SO_KEEPALIVE), 0)
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_KEEPALIVE), 15)
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_KEEPINTVL), 5)
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_KEEPCNT), 3)
        await session.close()
    }

    /// #860: a keepalive that fails at the socket must tear the session down (and so fail its channels), not be
    /// swallowed while the session reads as connected forever.
    func testKeepaliveSocketErrorTearsDownSession() async throws {
        let session = try await loggedIn(keepalive: .seconds(1))
        _ = try await session.exec("sleep 30")
        let opened = await waitUntil(5) { self.liveChannels(session) == 1 }
        XCTAssertNotNil(opened, "the exec channel never opened")
        let fd = session.core.queue.sync { session.core.fd }
        XCTAssertGreaterThanOrEqual(fd, 0)
        // Sever the transport so the next keepalive send fails at once (EPIPE), while reads give no usable error.
        XCTAssertEqual(shutdown(fd, SHUT_RDWR), 0)
        let failed = await waitUntil(5) { session.core.queue.sync { session.core.failure } != nil }
        XCTAssertNotNil(failed, "the session stayed open after a keepalive socket error")
        let closed = await waitUntil(3) { self.liveChannels(session) == 0 }
        XCTAssertNotNil(closed, "the active channel was left open")
    }

    func testCloseEndsOpenChannelsAndRefusesNewWork() async throws {
        let session = try await loggedIn()
        let channel = try await session.exec("sleep 30")
        let reader = Task { try await self.collect(channel.stdout) }
        await session.close()
        do {
            _ = try await withTimeout(2) { try await reader.value }
            XCTFail("stream ended without error after session close")
        } catch let e as SSHError {
            XCTAssertEqual(e, .closed)
        }
        do {
            _ = try await session.exec("true")
            XCTFail("exec after close")
        } catch let e as SSHError {
            XCTAssertEqual(e, .closed)
        }
    }

    // MARK: - Connect failures and cancellation

    func testCancelDuringConnectReturnsWithinOneSecond() async throws {
        try perfBudgetGate()
        let silent = try SilentListener()
        defer { silent.close() }
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: silent.port, connectTimeout: nil, keepaliveInterval: nil))
        let task = Task { try await session.connect { _ in true } }
        try await Task.sleep(nanoseconds: 300_000_000)
        let cancelledAt = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("connect finished against a silent server")
        } catch is CancellationError {
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
        let elapsed = ContinuousClock.now - cancelledAt
        XCTAssertLessThan(elapsed, .seconds(1))
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        print("SP05-METRIC cancel_to_return_ms=\(String(format: "%.2f", ms))")
    }

    func testConnectTimeoutIsClassified() async throws {
        try perfBudgetGate()
        let silent = try SilentListener()
        defer { silent.close() }
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: silent.port, connectTimeout: .milliseconds(400), keepaliveInterval: nil))
        let start = ContinuousClock.now
        do {
            try await session.connect { _ in true }
            XCTFail("connect finished against a silent server")
        } catch let e as SSHError {
            XCTAssertEqual(e, .timedOut)
        }
        XCTAssertLessThan(ContinuousClock.now - start, .milliseconds(1400))
    }

    func testRefusedPortIsANetworkError() async throws {
        let silent = try SilentListener()
        let port = silent.port
        silent.close()
        let session = SSHSession(configuration: SSHConfiguration(host: "127.0.0.1", port: port, keepaliveInterval: nil))
        do {
            try await session.connect { _ in true }
            XCTFail("connected to a closed port")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .network, "\(e)")
        }
    }
}

final class Locked<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ v: T) { value = v }
    func set(_ v: T) { lock.lock(); value = v; lock.unlock() }
    func get() -> T { lock.lock(); defer { lock.unlock() }; return value }
}
#endif
