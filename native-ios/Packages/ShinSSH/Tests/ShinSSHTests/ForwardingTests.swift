import Foundation
@testable import ShinSSH
import XCTest

// Host-only: these start processes (sshd, go, ssh-keygen), which iOS lacks.
#if os(macOS)

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

/// Reads a channel's stdout incrementally across protocol steps.
final class StreamReader {
    private var it: AsyncThrowingStream<Data, Error>.AsyncIterator
    private(set) var buffer = Data()

    init(_ stream: AsyncThrowingStream<Data, Error>) {
        it = stream.makeAsyncIterator()
    }

    /// Reads until `buffer` has `count` bytes; returns them and keeps the rest.
    func read(_ count: Int) async throws -> Data {
        while buffer.count < count {
            guard let chunk = try await it.next() else { throw SSHError.closed }
            buffer.append(chunk)
        }
        let out = buffer.prefix(count)
        buffer = Data(buffer.dropFirst(count))
        return Data(out)
    }

    /// Reads up to and including `marker`.
    func read(through marker: String) async throws -> Data {
        let m = Data(marker.utf8)
        while true {
            if let r = buffer.firstRange(of: m) {
                let out = buffer[..<r.upperBound]
                buffer = Data(buffer[r.upperBound...])
                return Data(out)
            }
            guard let chunk = try await it.next() else { throw SSHError.closed }
            buffer.append(chunk)
        }
    }

    func readToEnd() async throws -> Data {
        while let chunk = try await it.next() { buffer.append(chunk) }
        defer { buffer = Data() }
        return buffer
    }
}

func randomBytes(_ n: Int) -> Data {
    var g = SystemRandomNumberGenerator()
    return Data((0..<n).map { _ in UInt8.random(in: 0...255, using: &g) })
}

/// SP-06 P3: `direct-streamlocal@openssh.com` to a Unix socket on the
/// server, and a WebSocket handshake over it (Rex's transport).
final class StreamLocalTests: ShinSSHTestCase {
    private var sshd: TestSSHD!
    private var servers: [UnixSocketServer] = []

    override func setUpWithError() throws {
        sshd = try TestSSHD()
    }

    override func tearDown() {
        servers.forEach { $0.stop() }
        servers = []
        sshd?.stop()
        sshd = nil
    }

    private func socketPath(_ name: String) -> String {
        sshd.dir.appendingPathComponent(name).path
    }

    private func loggedIn() async throws -> SSHSession {
        let session = SSHSession(configuration: SSHConfiguration(
            host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10), keepaliveInterval: nil))
        let expected = sshd.hostFingerprint
        let key = sshd.clientKey
        try await withTimeout(60) {
            try await session.connect { $0.sha256Fingerprint == expected }
            try await session.authenticate(username: TestSSHD.user, privateKey: key)
        }
        return session
    }

    func testStreamLocalEchoRoundTripsOneMiBByteExact() async throws {
        let server = try UnixSocketServer(path: socketPath("echo.sock"), mode: .echo)
        servers.append(server)
        let session = try await loggedIn()
        let ch = try await session.openStreamLocal(path: server.path)
        let payload = randomBytes(1 << 20)
        let t0 = ContinuousClock.now
        let echoed = Task {
            var all = Data()
            for try await chunk in ch.stdout { all.append(chunk) }
            return all
        }
        for off in stride(from: 0, to: payload.count, by: 64 * 1024) {
            try await ch.write(payload.subdata(in: off..<min(off + 64 * 1024, payload.count)))
        }
        try await ch.sendEOF()
        let got = try await withTimeout(30) { try await echoed.value }
        let elapsed = ContinuousClock.now - t0
        XCTAssertEqual(got.count, payload.count)
        XCTAssertTrue(got == payload, "1 MiB echo differs")
        XCTAssertTrue(sshd.events().contains("streamlocal path=\(server.path) ok=true"), "\(sshd.events())")
        print("SP06-METRIC streamlocal_echo_bytes=\(got.count) equal=\(got == payload) elapsed=\(elapsed)")
        _ = try await ch.exitStatus()
        await session.close()
    }

    func testWebSocketHandshakeOverStreamLocal() async throws {
        let server = try UnixSocketServer(path: socketPath("rex.sock"), mode: .webSocket)
        servers.append(server)
        let session = try await loggedIn()
        let ch = try await session.openStreamLocal(path: server.path)
        let reader = StreamReader(ch.stdout)

        let key = randomBytes(16).base64EncodedString()
        let request = "GET /control HTTP/1.1\r\nHost: localhost\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"
            + "Sec-WebSocket-Key: \(key)\r\nSec-WebSocket-Version: 13\r\n\r\n"
        try await ch.write(request)
        let head = String(decoding: try await reader.read(through: "\r\n\r\n"), as: UTF8.self)
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 101 "), head)
        XCTAssertTrue(head.contains("Sec-WebSocket-Accept: \(webSocketAccept(key))\r\n"), head)

        // One masked text frame (RFC 6455 §5.3), echoed back unmasked.
        let text = Data("{\"type\":\"hello\",\"revision\":24}".utf8)
        let mask = randomBytes(4)
        var frame = Data([0x81, 0x80 | UInt8(text.count)]) + mask
        frame.append(Data(text.enumerated().map { $0.element ^ mask[$0.offset % 4] }))
        try await ch.write(frame)
        let hdr = try await reader.read(2)
        XCTAssertEqual(hdr[0], 0x81, "FIN + text")
        XCTAssertEqual(hdr[1] & 0x80, 0, "server frames are unmasked")
        let body = try await reader.read(Int(hdr[1] & 0x7f))
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "echo:" + String(decoding: text, as: UTF8.self))
        let rest = try await reader.readToEnd()
        XCTAssertEqual(rest.count, 0)
        await session.close()
    }

    func testWebSocketAcceptMatchesRFCExample() {
        // RFC 6455 §1.3.
        XCTAssertEqual(webSocketAccept("dGhlIHNhbXBsZSBub25jZQ=="), "s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
    }

    func testStreamLocalToMissingSocketIsChannelError() async throws {
        let session = try await loggedIn()
        let missing = socketPath("missing.sock")
        do {
            _ = try await session.openStreamLocal(path: missing)
            XCTFail("opened a missing socket")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .channel, "\(e)")
        }
        // The session is still usable.
        let ch = try await session.exec("echo still-here")
        let out = try await StreamReader(ch.stdout).readToEnd()
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "still-here\n")
        await session.close()
    }

    func testStreamLocalAndShellRunSideBySide() async throws {
        let server = try UnixSocketServer(path: socketPath("echo2.sock"), mode: .echo)
        servers.append(server)
        let session = try await loggedIn()
        let sock = try await session.openStreamLocal(path: server.path)
        let shell = try await session.exec("cat")
        let sockReader = StreamReader(sock.stdout)
        let shellReader = StreamReader(shell.stdout)
        for i in 0..<20 {
            try await sock.write("sock-\(i)\n")
            try await shell.write("cat-\(i)\n")
            let a = try await sockReader.read(through: "\n")
            let b = try await shellReader.read(through: "\n")
            XCTAssertEqual(String(decoding: a, as: UTF8.self), "sock-\(i)\n")
            XCTAssertEqual(String(decoding: b, as: UTF8.self), "cat-\(i)\n")
        }
        await sock.close()
        await shell.close()
        await session.close()
    }
}

/// SP-06 P4: a second SSH session nested in a channel of the first
/// (ProxyJump): `direct-tcpip` through sshd A to sshd B, libssh2 for B
/// running over custom send/recv callbacks on that channel.
final class JumpTests: ShinSSHTestCase {
    private var hopA: TestSSHD!
    private var hopB: TestSSHD!

    override func setUpWithError() throws {
        hopA = try TestSSHD()
        hopB = try TestSSHD()
    }

    override func tearDown() {
        hopA?.stop()
        hopB?.stop()
        hopA = nil
        hopB = nil
    }

    private func config(_ s: TestSSHD) -> SSHConfiguration {
        SSHConfiguration(host: "127.0.0.1", port: s.port, connectTimeout: .seconds(10), keepaliveInterval: nil)
    }

    private func loginA() async throws -> SSHSession {
        let a = SSHSession(configuration: config(hopA))
        let fp = hopA.hostFingerprint
        try await a.connect { $0.sha256Fingerprint == fp }
        try await a.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        return a
    }

    /// B through A; B's host key is pinned like a direct connection.
    private func loginB(via a: SSHSession) async throws -> SSHSession {
        let tunnel = try await a.openDirectTCPIP(host: "127.0.0.1", port: hopB.port)
        let b = SSHSession(configuration: config(hopB), tunnel: tunnel)
        let fp = hopB.hostFingerprint
        try await b.connect { $0.sha256Fingerprint == fp }
        try await b.authenticate(username: TestSSHD.user, privateKey: hopB.clientKey)
        return b
    }

    func testExecOnSecondHopThroughFirst() async throws {
        let a = try await loginA()
        let b = try await loginB(via: a)
        let ch = try await b.exec("echo nested-$((6*7)); echo err >&2; exit 4")
        async let err = StreamReader(ch.stderr).readToEnd()
        let out = try await StreamReader(ch.stdout).readToEnd()
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "nested-42\n")
        let errText = try await err
        XCTAssertEqual(String(decoding: errText, as: UTF8.self), "err\n")
        let status = try await ch.exitStatus()
        XCTAssertEqual(status, 4)
        XCTAssertTrue(hopA.events().contains("direct-tcpip host=127.0.0.1 port=\(hopB.port) ok=true"), "\(hopA.events())")
        XCTAssertTrue(hopB.events().contains("auth publickey user=example type=ssh-ed25519 ok=true"), "\(hopB.events())")
        // B's credentials never reached A.
        XCTAssertFalse(hopA.events().contains { $0.hasPrefix("auth publickey") })
        await b.close()
        await a.close()
    }

    func testOneMiBThroughNestedSessionIsByteExact() async throws {
        let a = try await loginA()
        let b = try await loginB(via: a)
        let ch = try await b.exec("cat")
        let payload = randomBytes(1 << 20)
        let t0 = ContinuousClock.now
        let stdout = ch.stdout
        let echoed = Task { try await StreamReader(stdout).readToEnd() }
        for off in stride(from: 0, to: payload.count, by: 64 * 1024) {
            try await ch.write(payload.subdata(in: off..<min(off + 64 * 1024, payload.count)))
        }
        try await ch.sendEOF()
        let got = try await withTimeout(30) { try await echoed.value }
        let elapsed = ContinuousClock.now - t0
        XCTAssertEqual(got.count, payload.count)
        XCTAssertTrue(got == payload, "nested 1 MiB differs")
        print("SP06-METRIC jump_cat_bytes=\(got.count) equal=\(got == payload) elapsed=\(elapsed)")
        await b.close()
        await a.close()
    }

    func testFirstHopDyingFailsNestedSessionWithinTwoSeconds() async throws {
        try perfBudgetGate()
        let a = try await loginA()
        let b = try await loginB(via: a)
        let ch = try await b.exec("sleep 30")
        let t0 = ContinuousClock.now
        hopA.stop() // kills sshd A: its TCP connection and the tunnel go away
        hopA = nil
        let error: Error? = try await withTimeout(5) {
            do {
                for try await _ in ch.stdout {}
                return nil
            } catch {
                return error
            }
        }
        let elapsed = ContinuousClock.now - t0
        let e = try XCTUnwrap(error as? SSHError, "nested channel ended without an SSHError: \(String(describing: error))")
        XCTAssertEqual(e.kind, .network, "\(e)")
        XCTAssertLessThan(elapsed, .seconds(2))
        // New work on B fails fast with the same class.
        do {
            _ = try await b.exec("true")
            XCTFail("exec on a dead nested session")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .network, "\(e)")
        }
        print("SP06-METRIC jump_first_hop_death_to_error=\(elapsed) error=\(e)")
        await b.close()
        await a.close()
    }

    func testTunnelToClosedPortIsChannelError() async throws {
        let a = try await loginA()
        let closed = try SilentListener()
        let port = closed.port
        closed.close() // nothing listens there now
        do {
            _ = try await a.openDirectTCPIP(host: "127.0.0.1", port: port)
            XCTFail("opened a tunnel to a closed port")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .channel, "\(e)")
        }
        await a.close()
    }

    func testNestedHostKeyMismatchIsRejected() async throws {
        let a = try await loginA()
        let tunnel = try await a.openDirectTCPIP(host: "127.0.0.1", port: hopB.port)
        let b = SSHSession(configuration: config(hopB), tunnel: tunnel)
        let wrong = hopA.hostFingerprint
        do {
            try await b.connect { $0.sha256Fingerprint == wrong }
            XCTFail("accepted B with A's host key")
        } catch let e as SSHError {
            XCTAssertEqual(e.kind, .hostKey, "\(e)")
        }
        XCTAssertFalse(hopB.events().contains { $0.hasPrefix("auth ") })
        // A is unaffected.
        let ch = try await a.exec("echo a-ok")
        let out = try await StreamReader(ch.stdout).readToEnd()
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "a-ok\n")
        await a.close()
    }
}
#endif
