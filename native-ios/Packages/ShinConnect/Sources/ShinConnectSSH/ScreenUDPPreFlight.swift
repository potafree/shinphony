import ShinConnect
import ShinSSH

/// Whether Remote Screen may probe the UDP media fast path for a connection,
/// and where (#939, PR-A2, L1-7). Checked before any UDP socket exists:
///   1. the user's per-server switch is off  → skip (no lookup)
///   2. the plan has jump hosts (ProxyJump)  → skip (no lookup: the socket's
///      peer would be the bastion)
///   3. `getpeername` gives no address       → skip
///   4. the peer is loopback (`127.0.0.0/8`, `::1`; an on-device tunnel app)
///      → skip, unless a test allows it
///   otherwise → allow, aimed at exactly that address (scope id kept, NAT64 as is).
/// A skip carries no address, so a caller cannot send anything on it.
public enum ScreenUDPPreFlight {
    public enum SkipReason: Sendable, Hashable {
        case userDisabled
        case proxyJump
        case noPeerAddress
        case loopback
    }

    public enum Decision: Sendable, Hashable {
        case allow(PeerSocketAddress)
        case skip(SkipReason)
    }

    public static func decide(
        plan: ConnectionPlan, udpEnabled: Bool, allowLoopbackForTests: Bool = false,
        peerAddress: () async -> PeerSocketAddress?
    ) async -> Decision {
        guard udpEnabled else { return .skip(.userDisabled) }
        guard plan.allowsDirectUDP else { return .skip(.proxyJump) }
        guard let peer = await peerAddress() else { return .skip(.noPeerAddress) }
        if peer.isLoopback && !allowLoopbackForTests { return .skip(.loopback) }
        return .allow(peer)
    }

    /// The same, with the peer of the target session's own socket.
    public static func decide(
        plan: ConnectionPlan, udpEnabled: Bool, session: SSHSession, allowLoopbackForTests: Bool = false
    ) async -> Decision {
        await decide(plan: plan, udpEnabled: udpEnabled, allowLoopbackForTests: allowLoopbackForTests) {
            await session.peerSocketAddress
        }
    }

    /// The same, with the peer of the pooled connection's target socket (nil for ProxyJump chains and fakes).
    public static func decide(
        plan: ConnectionPlan, udpEnabled: Bool, allowLoopbackForTests: Bool = false, connection: any ChainConnection
    ) async -> Decision {
        await decide(plan: plan, udpEnabled: udpEnabled, allowLoopbackForTests: allowLoopbackForTests) {
            guard let peer = await connection.peerAddress else { return nil }
            switch peer.bytes.count {
            case 4: return .ipv4(peer.bytes)
            case 16: return .ipv6(peer.bytes, scopeID: peer.scopeID)
            default: return nil
            }
        }
    }
}
