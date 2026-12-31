import Darwin
import Foundation

/// The address the session's TCP socket is connected to, from `getpeername`
/// (#939, PR-A2). The Remote Screen UDP fast path aims here instead of
/// resolving the host name again: Split-DNS, round-robin and fake-IP VPNs can
/// answer differently than the address SSH actually reached, and an
/// `AF_INET`-first lookup breaks IPv6-only (NAT64) networks. IPv6 keeps its
/// link-local scope id; a NAT64-synthesized `64:ff9b::/96` address stays
/// IPv6 (the carrier translates the UDP the same way it translates TCP).
public enum PeerSocketAddress: Sendable, Hashable {
    /// 4 address bytes.
    case ipv4([UInt8])
    /// 16 address bytes and the `sin6_scope_id`.
    case ipv6([UInt8], scopeID: UInt32)

    /// From a filled `sockaddr_storage` (`AF_INET` or `AF_INET6`); nil for any other family.
    public init?(storage: sockaddr_storage) {
        var s = storage
        switch Int32(s.ss_family) {
        case AF_INET:
            let a = withUnsafeBytes(of: &s) { $0.load(as: sockaddr_in.self) }
            self = .ipv4(withUnsafeBytes(of: a.sin_addr) { Array($0) })
        case AF_INET6:
            let a = withUnsafeBytes(of: &s) { $0.load(as: sockaddr_in6.self) }
            self = .ipv6(withUnsafeBytes(of: a.sin6_addr) { Array($0) }, scopeID: a.sin6_scope_id)
        default:
            return nil
        }
    }

    /// `getpeername(fd)`; nil when the socket is not connected (or not a socket).
    public static func ofConnectedSocket(_ fd: Int32) -> PeerSocketAddress? {
        guard fd >= 0 else { return nil }
        var storage = sockaddr_storage()
        var length = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let rc = withUnsafeMutablePointer(to: &storage) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getpeername(fd, $0, &length) }
        }
        guard rc == 0 else { return nil }
        return PeerSocketAddress(storage: storage)
    }

    /// The raw address: 4 or 16 bytes.
    public var bytes: [UInt8] {
        switch self {
        case let .ipv4(b): b
        case let .ipv6(b, _): b
        }
    }

    public var scopeID: UInt32 {
        if case let .ipv6(_, scope) = self { return scope }
        return 0
    }

    /// `127.0.0.0/8`, `::1` or IPv4-mapped loopback: an on-device tunnel, not the host.
    public var isLoopback: Bool {
        switch self {
        case let .ipv4(b):
            return b.first == 127
        case let .ipv6(b, _):
            if b == [UInt8](repeating: 0, count: 15) + [1] { return true }
            let mapped = b.prefix(10).allSatisfy { $0 == 0 } && b.count == 16 && b[10] == 0xFF && b[11] == 0xFF
            return mapped && b[12] == 127
        }
    }

    /// The RFC 6052 well-known NAT64 prefix `64:ff9b::/96`.
    public var isNAT64: Bool {
        guard case let .ipv6(b, _) = self, b.count == 16 else { return false }
        return b[0] == 0 && b[1] == 0x64 && b[2] == 0xFF && b[3] == 0x9B && b[4..<12].allSatisfy { $0 == 0 }
    }
}

extension SSHSession {
    /// The address this session's own socket is connected to (#939). nil
    /// before connect, after close, and for a session nested in another
    /// session's `direct-tcpip` channel (ProxyJump): its fd is a placeholder,
    /// and the peer of the outer socket would be the bastion, not the target.
    public var peerSocketAddress: PeerSocketAddress? {
        get async {
            let core = self.core
            return await withCheckedContinuation { cont in
                core.queue.async {
                    guard core.tunnel == nil, core.failure == nil, core.session != nil else {
                        cont.resume(returning: nil)
                        return
                    }
                    cont.resume(returning: PeerSocketAddress.ofConnectedSocket(core.fd))
                }
            }
        }
    }
}
