import Darwin
import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// PW-D1 (#979): liveness can be retuned after connect (TCP drop time, TCP and SSH keepalive) and probed on demand.
final class SSHLivenessTests: ShinSSHTestCase {
    private var sshd: TestSSHD!

    override func setUpWithError() throws {
        sshd = try TestSSHD()
    }

    override func tearDown() {
        sshd?.stop()
        sshd = nil
    }

    private func loggedIn(keepalive: Duration? = nil, liveness: SSHLivenessPolicy? = nil) async throws -> SSHSession {
        var config = SSHConfiguration(host: "127.0.0.1", port: sshd.port, connectTimeout: .seconds(10),
                                      keepaliveInterval: keepalive)
        config.liveness = liveness
        let session = SSHSession(configuration: config)
        let expected = sshd.hostFingerprint
        try await session.connect { $0.sha256Fingerprint == expected }
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        return session
    }

    private func intOption(_ fd: Int32, _ level: Int32, _ name: Int32) -> Int32? {
        var value: Int32 = 0
        var size = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(fd, level, name, &value, &size) == 0 else { return nil }
        return value
    }

    private func keepaliveEvents() -> Int {
        sshd.events().filter { $0 == "global keepalive@libssh2.org" }.count
    }

    func testPolicyDerivesTCPIdleFromKeepalive() {
        XCTAssertEqual(SSHLivenessPolicy(keepaliveSeconds: 30, tcpDropSeconds: 20).effectiveTCPKeepaliveIdleSeconds, 60)
        XCTAssertEqual(SSHLivenessPolicy(keepaliveSeconds: 0, tcpDropSeconds: 45).effectiveTCPKeepaliveIdleSeconds, 0)
        XCTAssertEqual(SSHLivenessPolicy(keepaliveSeconds: 30, tcpDropSeconds: 20, tcpKeepaliveIdleSeconds: 7)
            .effectiveTCPKeepaliveIdleSeconds, 7)
    }

    func testSetLivenessAppliesConnDropTimeAndKeepaliveIdle() async throws {
        let session = try await loggedIn()
        let fd = session.core.queue.sync { session.core.fd }
        await session.setLiveness(SSHLivenessPolicy(keepaliveSeconds: 10, tcpDropSeconds: 20))
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_RXT_CONNDROPTIME), 20)
        XCTAssertNotEqual(intOption(fd, SOL_SOCKET, SO_KEEPALIVE), 0)
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_KEEPALIVE), 20)
        await session.setLiveness(SSHLivenessPolicy(keepaliveSeconds: 60, tcpDropSeconds: 45))
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_RXT_CONNDROPTIME), 45)
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_KEEPALIVE), 120)
        await session.setLiveness(SSHLivenessPolicy(keepaliveSeconds: 0, tcpDropSeconds: 45))
        XCTAssertEqual(intOption(fd, SOL_SOCKET, SO_KEEPALIVE), 0)
        await session.close()
    }

    func testConfiguredLivenessIsAppliedAtConnect() async throws {
        let session = try await loggedIn(liveness: SSHLivenessPolicy(keepaliveSeconds: 15, tcpDropSeconds: 25))
        let fd = session.core.queue.sync { session.core.fd }
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_RXT_CONNDROPTIME), 25)
        XCTAssertEqual(intOption(fd, IPPROTO_TCP, TCP_KEEPALIVE), 30)
        XCTAssertTrue(session.core.queue.sync { session.core.keepaliveTimerActive })
        await session.close()
    }

    func testSetLivenessZeroKeepaliveStopsTicks() async throws {
        let session = try await loggedIn(keepalive: .seconds(1))
        XCTAssertTrue(session.core.queue.sync { session.core.keepaliveTimerActive })
        await session.setLiveness(SSHLivenessPolicy(keepaliveSeconds: 0, tcpDropSeconds: 0))
        XCTAssertFalse(session.core.queue.sync { session.core.keepaliveTimerActive })
        let before = keepaliveEvents()
        try await Task.sleep(nanoseconds: 3_500_000_000)
        let after = keepaliveEvents()
        print("PWD1-METRIC keepalive_events_3500ms_after_disable=\(after - before)")
        XCTAssertEqual(after, before, "keepalives kept ticking after setLiveness(keepaliveSeconds: 0)")
        await session.close()
    }

    func testSendKeepaliveProbeReachesTheServer() async throws {
        let session = try await loggedIn()
        let before = keepaliveEvents()
        let t0 = ContinuousClock.now
        try await session.sendKeepaliveProbe()
        try await session.sendKeepaliveProbe()
        let elapsed = ContinuousClock.now - t0
        print("PWD1-METRIC two_probes=\(elapsed)")
        XCTAssertLessThanOrEqual(elapsed, .seconds(5))
        var seen = 0
        let deadline = ContinuousClock.now + .seconds(3)
        while ContinuousClock.now < deadline {
            seen = keepaliveEvents() - before
            if seen >= 2 { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTAssertGreaterThanOrEqual(seen, 2, "\(sshd.events())")
        let ch = try await session.exec("printf ok")
        var out = Data()
        for try await chunk in ch.stdout { out.append(chunk) }
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "ok")
        await session.close()
    }

    func testSendKeepaliveProbeThrowsOnDeadSocket() async throws {
        let session = try await loggedIn()
        let fd = session.core.queue.sync { session.core.fd }
        XCTAssertEqual(shutdown(fd, SHUT_RDWR), 0)
        do {
            try await withTimeout(5) { try await session.sendKeepaliveProbe() }
            XCTFail("the probe succeeded on a dead socket")
        } catch {}
        XCTAssertNotNil(session.core.queue.sync { session.core.failure })
    }

    func testSendKeepaliveProbeThrowsAfterClose() async throws {
        let session = try await loggedIn()
        await session.close()
        do {
            try await session.sendKeepaliveProbe()
            XCTFail("the probe succeeded on a closed session")
        } catch {}
    }
}

#endif
