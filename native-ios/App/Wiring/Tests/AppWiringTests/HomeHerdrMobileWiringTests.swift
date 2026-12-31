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

private final class RecordingHcConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [],
        target: Hop(scope: .target, host: "studio.example", port: 22, username: "me", credential: .password(credentialID: "s1")),
        route: .directTCPIP
    )
    private let lock = NSLock()
    private var _hcChannels: [ScriptedHcChannel] = []

    var hcWrittenText: String {
        let requests = lock.withLock { _hcChannels.flatMap(\.requests) }
        return requests.compactMap { try? JSONSerialization.data(withJSONObject: $0) }
            .map { String(decoding: $0, as: UTF8.self) }.joined(separator: "\n")
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }

    func exec(_ command: String) async throws -> any ByteChannel {
        let channel = FakeByteChannel()
        if command == "uname -s" {
            channel.emit("Darwin\n")
        } else if command == RemoteShellCapabilities.posixProbeCommand {
            channel.emit("\(RemoteShellCapabilities.posixMarker)\n")
        } else if command == RemoteSessionDiscovery.posixCommand {
            channel.emit("__SHINPHONY_REMOTE_TMUX__\n__SHINPHONY_REMOTE_ZELLIJ__\n__SHINPHONY_REMOTE_SCREEN__\n__SHINPHONY_REMOTE_BYOBU__\n")
        } else if command.contains("connect --session") {
            // Return replies only after each request. Pre-buffering both replies and EOF races
            // the multiplex client's second write when the host is under parallel build load.
            let hcChannel = ScriptedHcChannel(listRows: [
                ["address": "t1a", "name": "live-agent", "created_ms": 100, "state": "live", "pid": 100],
                ["address": "t1b", "name": "done-agent", "created_ms": 90, "finished_ms": 120,
                 "state": "finished", "exit_code": 0, "reason": "exited"],
                ["address": "peer/t2", "name": "peer-root", "created_ms": 101, "state": "live", "pid": 101]
            ])
            lock.withLock { _hcChannels.append(hcChannel) }
            return hcChannel
        } else {
            channel.exitCode = 1
        }
        channel.end()
        return channel
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
    func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
    func close() async {}
}

final class HomeHerdrMobileWiringTests: XCTestCase {
    private let mini = ServerProfile(id: "mac-mini", name: "Mac mini", host: "192.0.2.10", port: 22, username: "dev")

    private var locked: ServerProfile {
        var server = ServerProfile(id: "vault", name: "Vault", host: "192.0.2.20", port: 22, username: "dev")
        server.protectedPasswordRef = "ref-locked"
        return server
    }

    /// (b) End-to-end: HcProvider parses older status_ms so a subsequent poll does NOT overwrite a newer push in HomePushStatus.
    func testOlderHcStatusMsPollDoesNotOverwriteNewerPushStatus() throws {
        let baseSec = 1_763_531_000
        func at(_ offset: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(baseSec + offset)) }

        let hello: [String: Any] = [
            "generation": 1,
            "core": ["id": "core-1"],
            "methods": ["terminal.list", "terminal.attach"],
        ]
        let row: [String: Any] = [
            "address": "t7",
            "name": "claude-shinsoku",
            "created_ms": (baseSec + 5) * 1000,
            "status_ms": (baseSec + 10) * 1000,
            "state": "live",
            "pid": 99,
            "reason": NSNull(),
            "status": ["app": "claude-code", "state": "working", "msg": "Editing files"],
        ]
        let targets = try HcProvider.parseSnapshot(hello, ["terminals": [row]], windows: false)
        let tree = ConversationTree.build([
            MachineTreeInput(server: mini, connected: true, discovered: targets),
        ])

        let store = AgentInventoryStore(clock: { at(600) })
        let route = AgentRouteContext(
            title: "claude-shinsoku", session: "default", thread: "th-1",
            route: "ev-2", multiplexer: "hc", window: "t7", agentSession: "s-1"
        )
        store.recordPush(
            mini.id,
            AgentPushInput(
                hostId: mini.id, eventId: "ev-2", status: "attention", project: "Shinsoku",
                agent: "claude", context: route, category: "approval_required",
                session: "s-1", at: at(20), body: "Run git push?"
            ),
            planRoute: route,
            now: at(20)
        )

        let merged = HomePushStatus.apply(tree, views: [mini.id: store.viewFor(mini.id, now: at(600))])
        let mergedRow = try XCTUnwrap(merged.tree.machines.first?.conversations.first { $0.target?.name == "t7" })
        XCTAssertEqual(mergedRow.activityLabel, "Approval")
        XCTAssertEqual(mergedRow.message, "Run git push?")
    }

    /// (c) TreePolling polls prompt-free servers on Home even with 0 open tabs, and never polls prompt-gated servers.
    func testTreePollingPollsPromptFreeServersWithZeroOpenTabsAndSkipsPromptingServers() async {
        let studio = ServerProfile(id: "studio", name: "Studio", host: "192.0.2.30", port: 22, username: "dev")
        let polled = Recorder<String>()
        let pool = DiscoveryPool(
            open: { server, _ in
                await polled.add(server.id)
                return FakeDiscoverySession()
            },
            idleTimeout: .zero
        )
        let loop = TreePollLoop(pool: pool)
        let first = await loop.tick(servers: [mini, locked, studio], snapshot: RegistrySnapshot(sessions: []))
        let second = await loop.tick(servers: [mini, locked, studio], snapshot: RegistrySnapshot(sessions: []))
        XCTAssertNotNil(first["mac-mini"])
        XCTAssertNil(first["vault"])
        XCTAssertNotNil(second["studio"])
        XCTAssertNil(second["vault"])
        let opened = await polled.items
        XCTAssertEqual(opened, ["mac-mini", "studio"])
        await loop.hide()
    }

    func testHomeDiscoveryWriteThroughUpdatesTreeStore() async {
        let connection = RecordingHcConnection()
        let ensurer = FakeEnsurer { .connected(EnsuredConnection(connection: connection, attach: nil, reused: false)) }
        let treeStore = HerdrTreeStore()
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil }, treeStore: treeStore)
        _ = await reads.read(mini)
        let root = RemoteSessionTarget(manager: .hc, name: "t1a", hcCoreId: "core1")
        XCTAssertEqual(treeStore.snapshot(for: root, serverID: mini.id)?.rows.map(\.address), ["t1a", "t1b", "peer/t2"])
        XCTAssertEqual(connection.hcWrittenText.components(separatedBy: "\"method\":\"terminal.list\"").count - 1, 1)
    }

    /// (a)/(e) HomeDiscoveryRead sends all:true to terminal.list so finished herdr sessions are discovered for History.
    func testHomeDiscoveryRequestsAllTerminalsIncludingFinished() async throws {
        let connection = RecordingHcConnection()
        let ensurer = FakeEnsurer { .connected(EnsuredConnection(connection: connection, attach: nil, reused: false)) }
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        let outcome = await reads.read(mini)
        XCTAssertEqual(outcome, .read)
        XCTAssertTrue(connection.hcWrittenText.contains("\"all\":true"), "expected all:true in \(connection.hcWrittenText)")
        let targets = await reads.discovered[mini.id]?.targets ?? []
        XCTAssertEqual(Set(targets.map(\.name)), ["t1a", "t1b"])
        let proofs = await reads.deadSessionProofs(for: [mini])
        let proof = try XCTUnwrap(proofs[mini.id])
        XCTAssertEqual(proof.succeededManagers, [.hc])
        XCTAssertEqual(proof.hostCoreID, "core1")
        XCTAssertEqual(proof.liveTargets.map(\.name), ["t1a"])
    }
}
