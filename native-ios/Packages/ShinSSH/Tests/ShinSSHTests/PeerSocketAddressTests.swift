import Darwin
import Foundation
@testable import ShinSSH
import XCTest

/// PR-A2 (#939) L1-7: the UDP fast path aims at the exact peer the SSH socket
/// is connected to (`getpeername`), never a fresh DNS answer: IPv4, IPv6 with
/// its link-local scope id, NAT64 `64:ff9b::/96` kept as IPv6.
final class PeerSocketAddressTests: XCTestCase {
    private func storage<T>(_ value: T) -> sockaddr_storage {
        var s = sockaddr_storage()
        withUnsafeMutableBytes(of: &s) { dst in withUnsafeBytes(of: value) { dst.copyMemory(from: $0) } }
        return s
    }

    func testIPv4FromSockaddr() throws {
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = UInt16(22).bigEndian
        a.sin_addr.s_addr = inet_addr("192.0.2.25")
        let peer = try XCTUnwrap(PeerSocketAddress(storage: storage(a)))
        XCTAssertEqual(peer, .ipv4([192, 0, 2, 25]))
        XCTAssertFalse(peer.isLoopback)
        XCTAssertFalse(peer.isNAT64)
        XCTAssertEqual(peer.bytes, [192, 0, 2, 25])
        XCTAssertEqual(peer.scopeID, 0)
    }

    func testIPv6LinkLocalKeepsScopeID() throws {
        var a = sockaddr_in6()
        a.sin6_family = sa_family_t(AF_INET6)
        a.sin6_port = UInt16(22).bigEndian
        let bytes: [UInt8] = [0xFE, 0x80, 0, 0, 0, 0, 0, 0, 0x1C, 0x2B, 0x3A, 0xFF, 0xFE, 0x49, 0x58, 0x67]
        withUnsafeMutableBytes(of: &a.sin6_addr) { $0.copyBytes(from: bytes) }
        a.sin6_scope_id = 4
        let peer = try XCTUnwrap(PeerSocketAddress(storage: storage(a)))
        XCTAssertEqual(peer, .ipv6(bytes, scopeID: 4))
        XCTAssertEqual(peer.scopeID, 4)
        XCTAssertFalse(peer.isLoopback)
    }

    func testNAT64PrefixStaysIPv6() throws {
        var a = sockaddr_in6()
        a.sin6_family = sa_family_t(AF_INET6)
        // 64:ff9b::cb00:710a = 203.0.113.10 synthesized by DNS64.
        let bytes: [UInt8] = [0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0, 0xCB, 0x00, 0x71, 0x0A]
        withUnsafeMutableBytes(of: &a.sin6_addr) { $0.copyBytes(from: bytes) }
        let peer = try XCTUnwrap(PeerSocketAddress(storage: storage(a)))
        XCTAssertEqual(peer, .ipv6(bytes, scopeID: 0), "no unmapping to IPv4: the carrier NAT64 translates")
        XCTAssertTrue(peer.isNAT64)
        XCTAssertFalse(peer.isLoopback)
    }

    func testLoopbackDetection() throws {
        XCTAssertTrue(PeerSocketAddress.ipv4([127, 0, 0, 1]).isLoopback)
        XCTAssertTrue(PeerSocketAddress.ipv4([127, 8, 9, 10]).isLoopback)
        XCTAssertFalse(PeerSocketAddress.ipv4([128, 0, 0, 1]).isLoopback)
        XCTAssertTrue(PeerSocketAddress.ipv6([UInt8](repeating: 0, count: 15) + [1], scopeID: 0).isLoopback)
        // ::ffff:127.0.0.1 (IPv4-mapped loopback) too.
        XCTAssertTrue(PeerSocketAddress.ipv6([UInt8](repeating: 0, count: 10) + [0xFF, 0xFF, 127, 0, 0, 1], scopeID: 0).isLoopback)
        XCTAssertFalse(PeerSocketAddress.ipv6([0x20, 0x01, 0x0D, 0xB8] + [UInt8](repeating: 0, count: 11) + [1], scopeID: 0).isLoopback)
    }

    func testUnknownFamilyIsNil() {
        var s = sockaddr_storage()
        s.ss_family = sa_family_t(AF_UNIX)
        XCTAssertNil(PeerSocketAddress(storage: s))
    }

    /// Real sockets: getpeername on a connected TCP socket, IPv4 and IPv6 loopback.
    func testGetpeernameOnConnectedSockets() throws {
        for (family, want) in [(AF_INET, PeerSocketAddress.ipv4([127, 0, 0, 1])),
                               (AF_INET6, PeerSocketAddress.ipv6([UInt8](repeating: 0, count: 15) + [1], scopeID: 0))] {
            let listener = socket(family, SOCK_STREAM, IPPROTO_TCP)
            XCTAssertGreaterThanOrEqual(listener, 0)
            defer { Darwin.close(listener) }
            var addr = sockaddr_storage()
            var len: socklen_t
            if family == AF_INET6 {
                var a = sockaddr_in6()
                a.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
                a.sin6_family = sa_family_t(AF_INET6)
                a.sin6_addr = in6addr_loopback
                addr = storage(a); len = socklen_t(MemoryLayout<sockaddr_in6>.size)
            } else {
                var a = sockaddr_in()
                a.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
                a.sin_family = sa_family_t(AF_INET)
                a.sin_addr.s_addr = inet_addr("127.0.0.1")
                addr = storage(a); len = socklen_t(MemoryLayout<sockaddr_in>.size)
            }
            let ok = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(listener, $0, len) } }
            try XCTSkipIf(ok != 0, "loopback family \(family) unavailable")
            XCTAssertEqual(listen(listener, 1), 0)
            var bound = sockaddr_storage()
            var boundLen = socklen_t(MemoryLayout<sockaddr_storage>.size)
            _ = withUnsafeMutablePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.getsockname(listener, $0, &boundLen) } }
            let client = socket(family, SOCK_STREAM, IPPROTO_TCP)
            defer { Darwin.close(client) }
            let rc = withUnsafePointer(to: &bound) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(client, $0, boundLen) } }
            XCTAssertEqual(rc, 0)
            XCTAssertEqual(PeerSocketAddress.ofConnectedSocket(client), want)
        }
        XCTAssertNil(PeerSocketAddress.ofConnectedSocket(-1))
    }
}

#if os(macOS)
/// The address on a real SSH session, and none for a session nested in a
/// `direct-tcpip` channel (ProxyJump): its fd is a placeholder, not the target.
final class SSHSessionPeerAddressTests: ShinSSHTestCase {
    private var sshd: TestSSHD!

    override func setUpWithError() throws { sshd = try TestSSHD() }
    override func tearDown() { sshd?.stop(); sshd = nil }

    func testDirectSessionReportsPeerAndNestedSessionReportsNone() async throws {
        let outer = SSHSession(configuration: SSHConfiguration(host: "127.0.0.1", port: sshd.port,
                                                               connectTimeout: .seconds(10)))
        let fingerprint = sshd.hostFingerprint
        let before = await outer.peerSocketAddress
        XCTAssertNil(before, "no socket before connect")
        try await outer.connect { $0.sha256Fingerprint == fingerprint }
        let peer = await outer.peerSocketAddress
        XCTAssertEqual(peer, .ipv4([127, 0, 0, 1]))
        _ = try await outer.authenticate(username: TestSSHD.user, password: TestSSHD.password)

        let tunnel = try await outer.openDirectTCPIP(host: "127.0.0.1", port: sshd.port)
        let inner = SSHSession(configuration: SSHConfiguration(host: "127.0.0.1", port: sshd.port,
                                                               connectTimeout: .seconds(10)), tunnel: tunnel)
        try await inner.connect { $0.sha256Fingerprint == fingerprint }
        let nested = await inner.peerSocketAddress
        XCTAssertNil(nested, "a ProxyJump hop has no socket of its own to the target")
        await inner.close()
        await outer.close()
        let closed = await outer.peerSocketAddress
        XCTAssertNil(closed)
    }
}
#endif
