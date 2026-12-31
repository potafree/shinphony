import Darwin
import Foundation
@testable import ShinSSH
import XCTest

#if os(macOS)

/// SH-1 (#611): name resolution runs off the session queue and inside the connect timeout; every resolved address
/// is tried in order.
final class ConnectAddressTests: ShinSSHTestCase {
    private var sshd: TestSSHD!

    override func setUpWithError() throws {
        sshd = try TestSSHD()
    }

    override func tearDown() {
        sshd?.stop()
        sshd = nil
    }

    /// `localhost` resolves to ::1 first, then 127.0.0.1; the test server listens on 127.0.0.1 only.
    func testUnreachableFirstIPv6AddressFallsBackToIPv4WithinTheConnectTimeout() async throws {
        let order = try SessionCore.systemResolve("localhost", sshd.port).map(\.family)
        try XCTSkipUnless(order.first == AF_INET6 && order.contains(AF_INET), "localhost resolves to \(order)")
        let session = SSHSession(configuration: SSHConfiguration(host: "localhost", port: sshd.port,
                                                                 connectTimeout: .seconds(5)))
        let expected = sshd.hostFingerprint
        let started = Date()
        try await session.connect { $0.sha256Fingerprint == expected }
        XCTAssertLessThan(Date().timeIntervalSince(started), 5)
        try await session.authenticate(username: TestSSHD.user, password: TestSSHD.password)
        let authed = await session.isAuthenticated
        XCTAssertTrue(authed)
        await session.close()
    }

    func testSlowResolutionCountsAgainstTheConnectTimeout() async throws {
        let session = SSHSession(configuration: SSHConfiguration(host: "example.invalid", port: sshd.port,
                                                                 connectTimeout: .seconds(1)))
        session.core.resolve = { _, _ in
            Thread.sleep(forTimeInterval: 5)
            return []
        }
        let started = Date()
        do {
            try await session.connect { _ in true }
            XCTFail("connected without an address")
        } catch let e as SSHError {
            XCTAssertEqual(e, .timedOut)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.5)
    }

    func testSlowResolutionDoesNotBlockTheSessionQueue() async throws {
        let session = SSHSession(configuration: SSHConfiguration(host: "example.invalid", port: sshd.port,
                                                                 connectTimeout: .seconds(10)))
        session.core.resolve = { _, _ in
            Thread.sleep(forTimeInterval: 3)
            return []
        }
        let connecting = Task { try await session.connect { _ in true } }
        try await Task.sleep(for: .milliseconds(200))
        let closedAt = Date()
        await session.close()
        XCTAssertLessThan(Date().timeIntervalSince(closedAt), 1)
        _ = try? await connecting.value
    }

    func testAnEmptyAnswerIsAResolveFailure() async throws {
        let session = SSHSession(configuration: SSHConfiguration(host: "example.invalid", port: sshd.port,
                                                                 connectTimeout: .seconds(5)))
        session.core.resolve = { _, _ in [] }
        do {
            try await session.connect { _ in true }
            XCTFail("connected without an address")
        } catch let e as SSHError {
            guard case .resolveFailed = e else { return XCTFail("\(e)") }
        }
    }
}

#endif
