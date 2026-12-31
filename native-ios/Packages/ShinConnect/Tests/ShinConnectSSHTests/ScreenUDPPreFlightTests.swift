import ShinConnect
import ShinConnectSSH
import ShinKit
import ShinSSH
import XCTest

/// PR-A2 (#939) L1-7 `test_pre_flight_never_probes`, client cases: ProxyJump,
/// loopback (an on-device tunnel) and the user's SSH-only switch send 0 UDP
/// datagrams. A skip carries no address, so no caller can open a socket; the
/// peer is not even looked up for ProxyJump or a disabled switch.
final class ScreenUDPPreFlightTests: XCTestCase {
    private actor Counter {
        var lookups = 0
        var udpOpens = 0
        func lookup() { lookups += 1 }
        func open() { udpOpens += 1 }
    }

    private func plan(jumps: Int) -> ConnectionPlan {
        let hops = (0..<jumps).map {
            Hop(scope: .jump(index: $0), host: "gateway\($0).example", port: 22, username: "example",
                credential: .storedKey(keyID: "k"))
        }
        return ConnectionPlan(jumps: hops, target: Hop(scope: .target, host: "workstation.example", port: 22,
                                                       username: "example", credential: .storedKey(keyID: "k")),
                              route: .directTCPIP)
    }

    /// The decision, then what a caller does with it: only `.allow` opens a UDP socket.
    private func run(jumps: Int, udpEnabled: Bool = true, allowLoopback: Bool = false, peer: PeerSocketAddress?,
                     counter: Counter) async -> ScreenUDPPreFlight.Decision {
        let decision = await ScreenUDPPreFlight.decide(plan: plan(jumps: jumps), udpEnabled: udpEnabled,
                                                       allowLoopbackForTests: allowLoopback) {
            await counter.lookup()
            return peer
        }
        if case .allow = decision { await counter.open() }
        return decision
    }

    func testProxyJumpSkipsWithoutLookingUpThePeer() async {
        for jumps in [1, 2] {
            let counter = Counter()
            let d = await run(jumps: jumps, peer: .ipv4([198, 51, 100, 7]), counter: counter)
            XCTAssertEqual(d, .skip(.proxyJump))
            let lookups = await counter.lookups, opens = await counter.udpOpens
            print("SCREEN_UDP_PREFLIGHT case=proxyJump jumps=\(jumps) lookups=\(lookups) udpOpens=\(opens)")
            XCTAssertEqual(lookups, 0)
            XCTAssertEqual(opens, 0)
        }
    }

    func testUserSSHOnlySkips() async {
        let counter = Counter()
        let d = await run(jumps: 0, udpEnabled: false, peer: .ipv4([192, 0, 2, 25]), counter: counter)
        XCTAssertEqual(d, .skip(.userDisabled))
        let lookups = await counter.lookups, opens = await counter.udpOpens
        XCTAssertEqual(lookups, 0)
        XCTAssertEqual(opens, 0)
    }

    func testLoopbackPeerSkipsUnlessTestsAllowIt() async {
        for peer in [PeerSocketAddress.ipv4([127, 0, 0, 1]), .ipv6([UInt8](repeating: 0, count: 15) + [1], scopeID: 0)] {
            let counter = Counter()
            let d = await run(jumps: 0, peer: peer, counter: counter)
            XCTAssertEqual(d, .skip(.loopback))
            let opens = await counter.udpOpens
            XCTAssertEqual(opens, 0)
            let allowed = await run(jumps: 0, allowLoopback: true, peer: peer, counter: Counter())
            XCTAssertEqual(allowed, .allow(peer))
        }
    }

    func testNoPeerAddressSkips() async {
        let counter = Counter()
        let d = await run(jumps: 0, peer: nil, counter: counter)
        XCTAssertEqual(d, .skip(.noPeerAddress))
        let opens = await counter.udpOpens
        XCTAssertEqual(opens, 0)
    }

    func testDirectPeersAreAllowedAsIs() async {
        let nat64 = PeerSocketAddress.ipv6([0, 0x64, 0xFF, 0x9B, 0, 0, 0, 0, 0, 0, 0, 0, 0xCB, 0x00, 0x71, 0x0A], scopeID: 0)
        let linkLocal = PeerSocketAddress.ipv6([0xFE, 0x80] + [UInt8](repeating: 0, count: 13) + [9], scopeID: 5)
        for peer in [PeerSocketAddress.ipv4([100, 64, 0, 42]), nat64, linkLocal] {
            let d = await run(jumps: 0, peer: peer, counter: Counter())
            XCTAssertEqual(d, .allow(peer), "the exact getpeername address, scope id kept")
        }
    }
}
