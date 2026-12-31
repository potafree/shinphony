import ShinStore
import AppCore
import AppWiring
import Foundation
import Inventory
import Sessions
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

final class FakeEnsurer: ConnectionEnsurer, @unchecked Sendable {
    private let lock = NSLock()
    private var _asked: [(EnsureTarget, ConnectIntent, EnsureEntry)] = []
    var answer: @Sendable () -> EnsureOutcome

    init(answer: @escaping @Sendable () -> EnsureOutcome) { self.answer = answer }

    var asked: [(EnsureTarget, ConnectIntent, EnsureEntry)] { lock.withLock { _asked } }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        lock.withLock { _asked.append((target, intent, entry)) }
        return answer()
    }
    func disconnect(_ targetID: String) async {}
    func connectionEnded(_ targetID: String) async {}
}

final class HomeDiscoveryReadTests: XCTestCase {
    func testWindowsDiscoveryPersistsWindowsPlatformCallback() async {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let connection = FakeChainConnection()
        connection.execScript = { command in
            if command == RemoteShellCapabilities.windowsProbeCommand { return (RemoteShellCapabilities.windowsMarker, 0) }
            return ("", 1)
        }
        let reads = HomeDiscoveryRead(ensurer: connected(connection), pins: { _ in nil }, onPlatformDetected: { id, platform in
            await ServerPlatformStore.record(serverID: id, platform: platform, defaults: defaults, receipt: receipt)
        })
        _ = await reads.read(studio)
        let actual = await ServerPlatformStore.read(serverID: studio.id, defaults: defaults)
        XCTAssertEqual(actual, "Windows")
    }


    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "me")
    private let field = "__SHINPHONY_FIELD__"

    private func linuxHost(tmux: Bool, hc: Bool, peerState: String? = nil) -> FakeChainConnection {
        let connection = FakeChainConnection()
        let field = field
        connection.execScript = { command in
            if command == "uname -s" { return ("Linux\n", 0) }
            if command == RemoteShellCapabilities.posixProbeCommand { return ("\(RemoteShellCapabilities.posixMarker)\n", 0) }
            if command == RemoteSessionDiscovery.posixCommand {
                let rows = tmux
                    ? "__SHINPHONY_AVAILABLE__\nwork\(field)0\(field)1\(field)$1\(field)100\(field)1700000000\(field)/srv\n" : ""
                return ("__SHINPHONY_REMOTE_TMUX__\n\(rows)__SHINPHONY_REMOTE_ZELLIJ__\n__SHINPHONY_REMOTE_SCREEN__\n__SHINPHONY_REMOTE_BYOBU__\n", 0)
            }
            if command.contains("connect --session") {
                guard hc else { return ("", 127) }
                let machines = peerState.map { ",\"machines\":[{\"name\":\"devbox\",\"state\":\"\($0)\"}]" } ?? ""
                return ("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"generation\":1,\"core\":{\"id\":\"core1\"},"
                    + "\"methods\":[\"terminal.list\",\"terminal.attach\"]}}\n"
                    + "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"terminals\":[{\"address\":\"t1a\",\"name\":null,"
                    + "\"created_ms\":100,\"state\":\"live\",\"pid\":100,\"reason\":null}]" + machines + "}}\n", 0)
            }
            return ("", 1)
        }
        return connection
    }

    private func connected(_ connection: FakeChainConnection) -> FakeEnsurer {
        FakeEnsurer { .connected(EnsuredConnection(connection: connection, attach: nil, reused: false)) }
    }

    func testHomeReadListsTmuxAndHcSessionsOfAReachableComputer() async throws {
        let ensurer = connected(linuxHost(tmux: true, hc: true))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let outcome = await reads.read(studio)
        XCTAssertEqual(outcome, .read)
        let all = await reads.discovered
        let found = try XCTUnwrap(all["s1"])
        XCTAssertEqual(Set(found.targets.map(\.manager)), [.tmux, .hc])
        XCTAssertEqual(found.targets.first { $0.manager == .hc }?.name, "t1a")
        XCTAssertNil(found.failure)
    }

    func testDeadSessionProofsRequireAcceptedCurrentProfileAndSuccessfulProvider() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil }, treeStore: HerdrTreeStore())
        let before = await reads.deadSessionProofs(for: [studio])
        XCTAssertTrue(before.isEmpty)
        _ = await reads.read(studio)
        let partial = await reads.deadSessionProofs(for: [studio])
        XCTAssertEqual(partial[studio.id]?.succeededManagers, [.tmux])
        XCTAssertEqual(partial[studio.id]?.liveTargets.map(\.manager), [.tmux])
        var changed = studio
        changed.port = 2200
        let edited = await reads.deadSessionProofs(for: [changed])
        XCTAssertTrue(edited.isEmpty)
        ensurer.answer = { .needsUser(.target) }
        _ = await reads.read(studio)
        let after = await reads.deadSessionProofs(for: [studio])
        XCTAssertTrue(after.isEmpty)
    }

    func testFederatedAbsenceRequiresConnectedPeerFromLatestRead() async {
        let store = HerdrTreeStore()
        let ensurer = connected(linuxHost(tmux: false, hc: true, peerState: "disconnected"))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil }, treeStore: store)
        let peer = RemoteSessionTarget(manager: .hc, name: "devbox/t6x", hcCoreId: "core1", hcCreatedMs: 1)
        let tab = OpenSession(id: "peer", serverID: studio.id, title: "Peer", target: peer)
        for state in ["disconnected", "connected", "reconnecting"] {
            let connection = linuxHost(tmux: false, hc: true, peerState: state)
            ensurer.answer = { .connected(EnsuredConnection(connection: connection, attach: nil, reused: false)) }
            let outcome = await reads.read(studio)
            XCTAssertEqual(outcome, .read)
            let proofs = await reads.deadSessionProofs(for: [studio])
            XCTAssertEqual(proofs[studio.id]?.succeededManagers, [.hc])
            XCTAssertEqual(proofs[studio.id]?.connectedHcPeers, state == "connected" ? ["devbox"] : [])
            XCTAssertEqual(proofs[studio.id]?.hcTreeEpoch, store.livenessSnapshot(for: peer, serverID: studio.id)?.snapshot.epoch)
            XCTAssertEqual(DeadSessionPruner.deadIDs(sessions: [tab], visibleSessionID: nil,
                                                     discoveryProofs: proofs, treeStore: store),
                           state == "connected" ? ["peer"] : [], "peer state: \(state)")
        }
    }

    func testHomeReadNeverPromptsAndUsesItsOwnConnectionID() async {
        let ensurer = connected(linuxHost(tmux: false, hc: true))
        _ = await HomeDiscoveryRead(ensurer: ensurer, pins: { _ in ["SHA256:pin"] }).read(studio)
        XCTAssertEqual(ensurer.asked.count, 1)
        XCTAssertEqual(ensurer.asked.first?.1, .silent)
        XCTAssertEqual(ensurer.asked.first?.0.attach, nil)
        XCTAssertEqual(ensurer.asked.first?.0.hostPins, ["SHA256:pin"])
        XCTAssertEqual(ensurer.asked.first?.0.id, HomeDiscoveryRead.ensureID(serverID: "s1"))
    }

    func testAComputerWithoutSessionManagersHasNoInventory() async throws {
        let reads = HomeDiscoveryRead(ensurer: connected(linuxHost(tmux: false, hc: false)), pins: { _ in nil })
        let outcome = await reads.read(studio)
        XCTAssertEqual(outcome, .noInventory)
        let all = await reads.discovered
        XCTAssertEqual(try XCTUnwrap(all["s1"]).targets, [])
    }

    func testAComputerThatNeedsTheUserIsSkippedWithoutAnError() async {
        let reads = HomeDiscoveryRead(ensurer: FakeEnsurer { .needsUser(.target) }, pins: { _ in nil })
        let outcome = await reads.read(studio)
        XCTAssertEqual(outcome, .noInventory)
        let found = await reads.discovered["s1"]
        XCTAssertNil(found)
    }

    func testAFailedConnectIsAFailedReadShownOnTheComputer() async throws {
        let failure = EnsureFailure(
            cause: .connect(ConnectFailure(hop: .target, stage: .session, cause: .refused)), attach: nil, rounds: 1)
        let reads = HomeDiscoveryRead(ensurer: FakeEnsurer { .failed(failure) }, pins: { _ in nil })
        let outcome = await reads.read(studio)
        XCTAssertEqual(outcome, .failed)
        let all = await reads.discovered
        XCTAssertNotNil(try XCTUnwrap(all["s1"]).failure)
    }

    func testForgetDropsRemovedComputers() async {
        let reads = HomeDiscoveryRead(ensurer: connected(linuxHost(tmux: true, hc: false)), pins: { _ in nil })
        _ = await reads.read(studio)
        await reads.keep(only: [])
        let found = await reads.discovered["s1"]
        XCTAssertNil(found)
    }

    private var locked: ServerProfile {
        var server = ServerProfile(id: "s2", name: "Vault", host: "vault.example", port: 22, username: "me")
        server.protectedPasswordRef = "ref"
        return server
    }

    func testStatusHeaderRefreshesAllServersWithSavedCredentials() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let other = ServerProfile(id: "s3", name: "Lab", host: "lab.example", port: 22, username: "me")
        await HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil }).readAll([studio, locked, other])
        XCTAssertEqual(Set(ensurer.asked.map(\.0.id)), [HomeDiscoveryRead.ensureID(serverID: "s1"), HomeDiscoveryRead.ensureID(serverID: "s3")])
    }

    func testFaceIDAuditThePassphrasePreCheckNeverUnlocksAProtectedSecret() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        await reads.readAll([locked])
        let entry = HomeEntryReads(read: { await reads.read($0) }, wouldPrompt: { entryReadMetadataWouldPrompt($0) }, clock: ManualClock())
        await entry.enter([locked])
        XCTAssertEqual(ensurer.asked.count, 0)
    }

    func testRefreshStatusesIfPossibleSkipsLockedProfilesAndRecentStatuses() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let clock = ManualClock()
        let entry = HomeEntryReads(read: { await reads.read($0) }, wouldPrompt: { entryReadMetadataWouldPrompt($0) }, clock: clock)
        await entry.enter([studio, locked])
        await entry.enter([studio, locked])
        XCTAssertEqual(ensurer.asked.count, 1)
    }

    func testSavingANewComputerConnectsOnceInteractively() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let outcome = await reads.saved(studio, isNew: true)
        XCTAssertEqual(outcome, .read)
        let interactive = ensurer.asked.filter { $0.1 == .interactive }
        XCTAssertEqual(interactive.count, 1)
        XCTAssertEqual(interactive.first?.0.id, HomeDiscoveryRead.ensureID(serverID: "s1"))
        XCTAssertEqual(interactive.first?.2, .tap)
    }

    func testSavingAnEditedComputerDoesNotPrompt() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let outcome = await reads.saved(studio, isNew: false)
        XCTAssertNil(outcome)
        XCTAssertTrue(ensurer.asked.filter { $0.1 == .interactive }.isEmpty)
    }

    func testASilentReadThatNeedsTheUserSaysTapToConnect() async {
        let reads = HomeDiscoveryRead(ensurer: FakeEnsurer { .needsUser(.target) }, pins: { _ in nil })
        _ = await reads.read(studio)
        let asks = await reads.asksToConnect([studio])
        XCTAssertEqual(asks, ["s1"])
        let tree = HomeTree.build(servers: [studio], snapshot: RegistrySnapshot(), discovered: [:]).markingNeedsUser(asks)
        XCTAssertEqual(tree.machines.first?.stateLabel, "Not connected · Tap to connect")
    }

    func testAComputerWhoseCredentialsWouldPromptAsksToConnect() async {
        let reads = HomeDiscoveryRead(ensurer: connected(linuxHost(tmux: true, hc: false)), pins: { _ in nil })
        await reads.readAll([locked])
        let asks = await reads.asksToConnect([locked, studio])
        XCTAssertEqual(asks, ["s2"])
    }

    func testAHeaderTapConnectsInteractively() async {
        let ensurer = connected(linuxHost(tmux: true, hc: false))
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in ["SHA256:pin"] })
        _ = await reads.connect(studio)
        XCTAssertEqual(ensurer.asked.first?.1, .interactive)
        XCTAssertEqual(ensurer.asked.first?.0.hostPins, ["SHA256:pin"])
        XCTAssertEqual(ensurer.asked.first?.0.attach, nil)
    }

    func testAfterTheTrustIsAcceptedTheNextHomeReadListsTheSessions() async throws {
        let ensurer = TrustOnceEnsurer(connection: linuxHost(tmux: true, hc: true), accept: true)
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let before = await reads.read(studio)
        XCTAssertEqual(before, .noInventory)
        let asking = await reads.asksToConnect([studio])
        XCTAssertEqual(asking, ["s1"])
        _ = await reads.connect(studio)
        let after = await reads.read(studio)
        XCTAssertEqual(after, .read)
        let all = await reads.discovered
        let found = try XCTUnwrap(all["s1"])
        XCTAssertEqual(Set(found.targets.map(\.manager)), [.tmux, .hc])
        let asked = await reads.asksToConnect([studio])
        XCTAssertEqual(asked, [])
        XCTAssertEqual(ensurer.prompts, 1)
    }

    func testCancelOnTheTrustPageKeepsTheComputerAskingToConnect() async {
        let ensurer = TrustOnceEnsurer(connection: linuxHost(tmux: true, hc: false), accept: false)
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let outcome = await reads.saved(studio, isNew: true)
        XCTAssertEqual(outcome, .noInventory)
        let asks = await reads.asksToConnect([studio])
        XCTAssertEqual(asks, ["s1"])
        let found = await reads.discovered["s1"]
        XCTAssertNil(found)
    }
}

/// A host whose key is not pinned yet: a silent ensure needs the user until an interactive one shows the trust page
/// once and the person accepts (or cancels).
final class TrustOnceEnsurer: ConnectionEnsurer, @unchecked Sendable {
    private let lock = NSLock()
    private let connection: FakeChainConnection
    private let accept: Bool
    private var trusted = false
    private var _prompts = 0

    init(connection: FakeChainConnection, accept: Bool) {
        self.connection = connection
        self.accept = accept
    }

    var prompts: Int { lock.withLock { _prompts } }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        let connected: Bool = lock.withLock {
            if trusted { return true }
            guard intent == .interactive else { return false }
            _prompts += 1
            trusted = accept
            return accept
        }
        if connected { return .connected(EnsuredConnection(connection: connection, attach: nil, reused: false)) }
        return intent == .interactive ? .cancelled : .needsUser(.target)
    }
    func disconnect(_ targetID: String) async {}
    func connectionEnded(_ targetID: String) async {}
}
