import AppCore
import AppWiring
import Foundation
import HomeUI
import Inventory
import Sessions
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

/// NR-98c round 2: the home read and the foreground connect of a new computer through the real `ConnectionPool`.
final class HomeConnectPoolTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "M3 Host", host: "127.0.0.1", port: 22, username: "bench")

    private func world(connection: FakeChainConnection, prompt: RecordingTrustPrompt) -> (ConnectionPool, HostKeyConnector) {
        let clock = ManualClock()
        let connector = HostKeyConnector(connection: connection)
        let pool = ConnectionPool(services: EnsureServices(
            connector: connector, knownHosts: MemoryHostRecords(), hostKeyPrompt: prompt,
            gate: CountingCredentialGate(needsUser: .no, outcome: .unlocked),
            secrets: { _ in ReadySecrets() }, targetCheck: PresentTargetCheck(),
            lifecycle: ManualLifecyclePhaseSource(.active), clock: clock,
            userWait: DeadlineUserWaitClock(clock: clock), trace: RecordingTraceSink()))
        return (pool, connector)
    }

    func testASilentReadThenTheForegroundConnectAsksToTrustOnceAndListsTheSessions() async throws {
        let prompt = RecordingTrustPrompt(.trust)
        let (pool, _) = world(connection: HomeHosts.linux(tmux: true), prompt: prompt)
        let reads = HomeDiscoveryRead(ensurer: pool, pins: { _ in nil })
        let silent = await reads.read(studio)
        XCTAssertEqual(silent, .noInventory)
        let asks = await reads.asksToConnect([studio])
        XCTAssertEqual(asks, ["s1"])
        let outcome = await reads.connect(studio)
        XCTAssertEqual(outcome, .read)
        let asked = await prompt.asked
        XCTAssertEqual(asked, 1)
        let all = await reads.discovered
        XCTAssertEqual(all["s1"]?.targets.map(\.name), ["work"])
        let after = await reads.asksToConnect([studio])
        XCTAssertEqual(after, [])
    }

    func testAForegroundConnectThatJoinsASilentReadInFlightStillAsksToTrust() async throws {
        let prompt = RecordingTrustPrompt(.trust)
        let (pool, connector) = world(connection: HomeHosts.linux(tmux: true), prompt: prompt)
        await connector.holdNext()
        let reads = HomeDiscoveryRead(ensurer: pool, pins: { _ in nil })
        let server = studio
        let silent = Task { await reads.read(server) }
        await connector.waitUntilHolding()
        let connect = Task { await reads.connect(server) }
        for _ in 0..<50 { await Task.yield() }
        await connector.release()
        let silentOutcome = await silent.value
        let connected = await connect.value
        XCTAssertEqual(connected, .read)
        XCTAssertNotEqual(silentOutcome, .failed)
        let asked = await prompt.asked
        XCTAssertEqual(asked, 1)
    }

    func testCancelOnTheTrustPageLeavesTheComputerAskingToConnectAndTheNextTapAsksAgain() async throws {
        let prompt = RecordingTrustPrompt(.reject, then: .trust)
        let (pool, _) = world(connection: HomeHosts.linux(tmux: true), prompt: prompt)
        let reads = HomeDiscoveryRead(ensurer: pool, pins: { _ in nil })
        _ = await reads.connect(studio)
        let asks = await reads.asksToConnect([studio])
        XCTAssertEqual(asks, ["s1"])
        let again = await reads.connect(studio)
        XCTAssertEqual(again, .read)
        let asked = await prompt.asked
        XCTAssertEqual(asked, 2)
    }

    // #732: the Home header follows the pool's live connection, not a discovery snapshot that can go stale.

    /// (1) A header tap (`connect.ensure ok trigger=tap`) leaves the pool holding `home:s1`: connected in one apply.
    func testAHeaderTapThatReadsTheSessionsMarksTheComputerConnected() async throws {
        let prompt = RecordingTrustPrompt(.trust)
        let (pool, _) = world(connection: HomeHosts.linux(tmux: true), prompt: prompt)
        let reads = HomeDiscoveryRead(ensurer: pool, pins: { _ in nil })
        let outcome = await reads.connect(studio)
        XCTAssertEqual(outcome, .read)

        let live = await pool.liveTargets()
        XCTAssertEqual(LiveConnections.serverIDs(in: live), ["s1"], "the pool holds home:s1")
        let tree = HomeTree.build(servers: [studio], snapshot: RegistrySnapshot(), discovered: await reads.discovered,
                                  live: LiveConnections.serverIDs(in: live))
        let machine = try XCTUnwrap(tree.machines.first)
        XCTAssertTrue(machine.connected)
        XCTAssertTrue(machine.stateLabel.contains("Connected"), machine.stateLabel)
        XCTAssertFalse(machine.asksToConnect)
        let snap = HomeListSnapshot.build(HomeListInput(tree: tree, expandedMachines: ["s1"]))
        let header = try XCTUnwrap(snap.allItems.first { $0.kind == .computerHeader })
        XCTAssertFalse(header.subtitle.contains("Not connected"), header.subtitle)
        XCTAssertFalse(snap.allItems.contains { $0.kind == .reconnect }, "no Reconnect row while connected")
    }

    /// (2) The pool session closes: the header goes back to "Not connected" (with Reconnect) in one apply, even
    /// though the previous discovery success is still stored.
    func testTheComputerGoesBackToNotConnectedWhenThePoolSessionCloses() async throws {
        let prompt = RecordingTrustPrompt(.trust)
        let (pool, _) = world(connection: HomeHosts.linux(tmux: true), prompt: prompt)
        let reads = HomeDiscoveryRead(ensurer: pool, pins: { _ in nil })
        let outcome = await reads.connect(studio)
        XCTAssertEqual(outcome, .read)
        let stored = await reads.discovered
        XCTAssertNil(stored["s1"]?.failure, "the (now stale) discovery success is still stored")

        await pool.disconnect(HomeDiscoveryRead.ensureID(serverID: "s1"))
        let live = await pool.liveTargets()
        XCTAssertTrue(LiveConnections.serverIDs(in: live).isEmpty)
        let tree = HomeTree.build(servers: [studio], snapshot: RegistrySnapshot(), discovered: stored,
                                  live: LiveConnections.serverIDs(in: live))
        let machine = try XCTUnwrap(tree.machines.first)
        XCTAssertFalse(machine.connected, "a closed pool session is not connected")
        XCTAssertFalse(machine.stateLabel.contains("Connected"), machine.stateLabel)
        let snap = HomeListSnapshot.build(HomeListInput(tree: tree, expandedMachines: ["s1"]))
        XCTAssertTrue(snap.allItems.contains { $0.kind == .reconnect })
    }

    /// (3) A failed discovery leaves the computer offline (its error stays visible).
    func testAFailedDiscoveryLeavesTheComputerOffline() async throws {
        let failure = EnsureFailure(
            cause: .connect(ConnectFailure(hop: .target, stage: .session, cause: .refused)), attach: nil, rounds: 1)
        let reads = HomeDiscoveryRead(ensurer: FakeEnsurer { .failed(failure) }, pins: { _ in nil })
        let outcome = await reads.read(studio)
        XCTAssertEqual(outcome, .failed)
        let tree = HomeTree.build(servers: [studio], snapshot: RegistrySnapshot(), discovered: await reads.discovered,
                                  live: [])
        let machine = try XCTUnwrap(tree.machines.first)
        XCTAssertFalse(machine.connected)
        XCTAssertNotNil(machine.error)
    }
}

enum HomeHosts {
    static func linux(tmux: Bool) -> FakeChainConnection {
        let field = "__SHINPHONY_FIELD__"
        let connection = FakeChainConnection()
        connection.execScript = { command in
            if command == "uname -s" { return ("Linux\n", 0) }
            if command == RemoteShellCapabilities.posixProbeCommand { return ("\(RemoteShellCapabilities.posixMarker)\n", 0) }
            if command == RemoteSessionDiscovery.posixCommand {
                let rows = tmux
                    ? "__SHINPHONY_AVAILABLE__\nwork\(field)0\(field)1\(field)$1\(field)100\(field)1700000000\(field)/srv\n" : ""
                return ("__SHINPHONY_REMOTE_TMUX__\n\(rows)__SHINPHONY_REMOTE_ZELLIJ__\n__SHINPHONY_REMOTE_SCREEN__\n__SHINPHONY_REMOTE_BYOBU__\n", 0)
            }
            return ("", 127)
        }
        return connection
    }
}

/// Checks every hop's host key like `ChainRunner`: no session before the key is trusted.
actor HostKeyConnector: ChainConnector {
    static let key = PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:m3-host")
    private let connection: FakeChainConnection
    private var holdOne = false
    private var held: CheckedContinuation<Void, Never>?
    private var holdingWaiters: [CheckedContinuation<Void, Never>] = []

    init(connection: FakeChainConnection) { self.connection = connection }

    func holdNext() { holdOne = true }

    func waitUntilHolding() async {
        if held != nil { return }
        await withCheckedContinuation { holdingWaiters.append($0) }
    }

    func release() {
        held?.resume()
        held = nil
    }

    func connect(_ plan: ConnectionPlan, hostKeys: any HopHostKeys, secrets: any HopSecrets) async -> ChainOutcome {
        if holdOne {
            holdOne = false
            await withCheckedContinuation { continuation in
                held = continuation
                holdingWaiters.forEach { $0.resume() }
                holdingWaiters = []
            }
        }
        for hop in plan.hops {
            switch await hostKeys.verify(Self.key, for: hop) {
            case .trusted: break
            case .needsUser: return .needsUser(hop.scope)
            case .rejected(let cause): return .failed(ConnectFailure(hop: hop.scope, stage: .session, cause: cause))
            }
        }
        return .connected(connection)
    }
}

actor RecordingTrustPrompt: HostKeyTrustPrompt {
    private var answers: [HostKeyDecision]
    private(set) var asked = 0

    init(_ first: HostKeyDecision, then rest: HostKeyDecision...) { answers = [first] + rest }

    func decide(_ question: HostKeyQuestion, note: KnownHostsNote) -> HostKeyDecision {
        asked += 1
        return answers.count > 1 ? answers.removeFirst() : answers[0]
    }
}

actor MemoryHostRecords: KnownHostRecords {
    private var book = KnownHostBook([])
    func load() -> KnownHostsRead { .readable(book) }
    func save(_ next: KnownHostBook) -> KnownHostsWrite {
        book = next
        return .saved
    }
}

struct ReadySecrets: HopSecrets {
    func secret(for hop: Hop) async -> SecretLookup { .ready(.password("example")) }
}

struct PresentTargetCheck: AttachTargetCheck {
    func check(_ target: RemoteSessionTarget, on connection: any ChainConnection, round: Int) async throws -> TargetAnswer {
        .present(target)
    }
}

final class LoggedEnsurerTests: XCTestCase {
    func testTheLogNamesOnlyTheKindOfTheIdNeverTheHost() {
        let home = LoggedEnsurer.idKind(EnsureRole.service(serverID: "6F1C-UUID").poolKey)
        XCTAssertTrue(home.hasPrefix("service#"))
        XCTAssertFalse(home.contains("6F1C"))
        XCTAssertTrue(LoggedEnsurer.idKind(EnsureRole.transfer(serverID: "x").poolKey).hasPrefix("transfer#"))
        XCTAssertTrue(LoggedEnsurer.idKind(EnsureRole.screen(serverID: "x").poolKey).hasPrefix("screen#"))
        XCTAssertTrue(LoggedEnsurer.idKind("abc").hasPrefix("session#"))
    }

    func testEveryOutcomeHasAKind() {
        XCTAssertEqual(LoggedEnsurer.kind(.cancelled), "cancelled")
        XCTAssertEqual(LoggedEnsurer.kind(.held(.background)), "held(background)")
        XCTAssertEqual(LoggedEnsurer.kind(.needsUser(.target)), "needs_user(target)")
        let failure = EnsureFailure(
            cause: .connect(ConnectFailure(hop: .target, stage: .session, cause: .hostKeyUntrusted)), attach: nil, rounds: 1)
        XCTAssertEqual(LoggedEnsurer.kind(.failed(failure)), "failed(\(ConnectCause.hostKeyUntrusted.rawValue))")
    }

    func testTheLoggedEnsurerPassesTheOutcomeThrough() async {
        let ensurer = LoggedEnsurer(FakeEnsurer { .needsUser(.target) })
        let plan = try? ConnectionPlan(profile: ServerProfile(id: "s1", name: "n", host: "127.0.0.1", port: 22, username: "u"))
        guard let plan else { return XCTFail("no plan") }
        let outcome = await ensurer.ensureConnected(EnsureTarget(role: .service(serverID: "s1"), plan: plan, attach: nil), intent: .silent, entry: .foreground)
        XCTAssertEqual(LoggedEnsurer.kind(outcome), "needs_user(target)")
    }
}
