import AppCore
import AppWiring
import Foundation
import Inventory
import ServerUI
import ShinConnect
import ShinKit
import ShinModels
import XCTest

/// #740 point 1: what Home knows about a computer's connect: in flight, retrying after a cause, or failed with it.
final class HomeConnectStatesTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 2222, username: "me")
    private let nas = ServerProfile(id: "s2", name: "NAS", host: "192.168.200.1", port: 22, username: "me")

    private func failure(_ cause: ConnectCause) -> ConnectFailure {
        ConnectFailure(hop: .target, stage: .session, cause: cause)
    }

    private func failed(_ cause: ConnectCause) -> FakeEnsurer {
        let failure = failure(cause)
        return FakeEnsurer { .failed(EnsureFailure(cause: .connect(failure), attach: nil, rounds: 3)) }
    }

    func testFailedConnectKeepsItsCause() async {
        let ensurer = failed(.dns)
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let outcome = await reads.connect(studio)
        XCTAssertEqual(outcome, .failed)
        let kept = await reads.failures
        XCTAssertEqual(kept["s1"], failure(.dns))
        // A silent read that fails keeps its cause too.
        ensurer.answer = { [failure = failure(.refused)] in
            .failed(EnsureFailure(cause: .connect(failure), attach: nil, rounds: 1))
        }
        _ = await reads.read(studio)
        let next = await reads.failures
        XCTAssertEqual(next["s1"], failure(.refused))
        // The next connect that works clears it.
        ensurer.answer = { .connected(EnsuredConnection(connection: FakeChainConnection(), attach: nil, reused: false)) }
        _ = await reads.read(studio)
        let cleared = await reads.failures
        XCTAssertNil(cleared["s1"])
        // A computer that was removed is forgotten.
        ensurer.answer = { [failure = failure(.dns)] in
            .failed(EnsureFailure(cause: .connect(failure), attach: nil, rounds: 1))
        }
        _ = await reads.read(studio)
        await reads.keep(only: [])
        let none = await reads.failures
        XCTAssertTrue(none.isEmpty)
    }

    func testComputerIsConnectingWhileConnectInFlight() {
        let states = HomeConnectStates.build(
            servers: [studio, nas], connecting: ["s1"], retrying: [:], failures: ["s1": failure(.dns)], device: "iPhone")
        XCTAssertEqual(states["s1"], .connecting(nil), "a connect in flight is shown before an older failure")
        XCTAssertNil(states["s2"])
        let tree = HomeTree.build(servers: [studio, nas], snapshot: RegistrySnapshot(), discovered: [:])
            .markingConnect(states)
        XCTAssertEqual(tree.machines.first { $0.serverId == "s1" }?.connect, .connecting(nil))
        XCTAssertNil(tree.machines.first { $0.serverId == "s2" }?.connect)
    }

    func testTheCauseOfTheLastFailedRoundIsShownWhileTheConnectGoesOn() {
        // The pool names its connects by typed role: Home's own is the computer's `.service` transport.
        let retrying = HomeConnectStates.retryingComputers([EnsureRole.service(serverID: "s1").poolKey: failure(.dns), "tab-7": failure(.refused)])
        XCTAssertEqual(retrying, ["s1": failure(.dns)])
        let states = HomeConnectStates.build(
            servers: [studio], connecting: ["s1"], retrying: retrying, failures: [:], device: "iPhone")
        XCTAssertEqual(states["s1"], .connecting(TreeConnectNote(
            status: "Can't find studio.example", detail: "Are you on its network or VPN?")))
        // A retry that nobody on Home started (a silent read's) does not turn the header into "Connecting".
        let silent = HomeConnectStates.build(
            servers: [studio], connecting: [], retrying: retrying, failures: [:], device: "iPhone")
        XCTAssertNil(silent["s1"])
    }

    func testAFailedComputerNamesItsHostAndTheNextCheck() {
        func state(_ server: ServerProfile, _ cause: ConnectCause, device: String = "iPhone") -> TreeConnectState? {
            HomeConnectStates.build(
                servers: [server], connecting: [], retrying: [:], failures: [server.id: failure(cause)], device: device)[server.id]
        }
        XCTAssertEqual(state(studio, .dns), .failed(TreeConnectNote(
            status: "Can't find studio.example", detail: "Are you on its network or VPN?")))
        XCTAssertEqual(state(studio, .refused), .failed(TreeConnectNote(
            status: "studio.example refused the connection", detail: "Is SSH running on port 2222?")))
        XCTAssertEqual(state(studio, .timeout, device: "iPad"), .failed(TreeConnectNote(
            status: "Can't reach studio.example", detail: "Check this iPad's connection.")))
        XCTAssertEqual(state(nas, .unreachable), .failed(TreeConnectNote(
            status: "Can't reach 192.168.200.1", detail: "Are you on its network or VPN?")))
        // Any other cause uses the failure page's own title and next step.
        let model = ConnectionFailureModel(failure: failure(.authRejected))
        XCTAssertEqual(state(studio, .authRejected), .failed(TreeConnectNote(status: model.title, detail: model.nextStep)))
    }

    func testPrivateLocalAndTailnetHostsAreOnTheComputersNetwork() {
        func local(_ host: String) -> Bool {
            HomeConnectStates.peer(ServerProfile(id: "x", name: "x", host: host, port: 22, username: "me"), device: "iPhone").isLocal
        }
        XCTAssertTrue(local("192.168.200.1"))
        XCTAssertTrue(local("mini.local"))
        XCTAssertTrue(local("demo-host"))
        XCTAssertTrue(local("100.100.0.6"), "tailnet address (100.100.0.7/10)")
        XCTAssertTrue(local("mini.tail1234.ts.net"))
        XCTAssertFalse(local("100.63.0.1"))
        XCTAssertFalse(local("100.128.0.1"))
        XCTAssertFalse(local("build.example.com"))
        XCTAssertFalse(local("203.0.113.7"))
    }
}
