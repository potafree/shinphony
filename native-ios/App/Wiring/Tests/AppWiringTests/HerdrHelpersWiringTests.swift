import AppCore
import AppWiring
import Foundation
import Inventory
import Sessions
import ShinConnect
import ShinKit
import ShinModels
import XCTest

/// #913 PR 2 wiring (spec §1.4, §2.3, §3.1, OD-2, OD-3, OD-5).
final class HerdrHelpersWiringTests: XCTestCase {
    private let parent = RemoteSessionTarget(
        manager: .hc, name: "t1a", hcCoreId: "core1", hcCreatedMs: 1, hcSession: "main")

    /// `hc ls --json` on the coordinator's computer: t1a has a blocked child, a working federated child with a
    /// grandchild, a finished child, a self-loop and an unrelated terminal.
    private let listOutput = """
    {"terminals":[
      {"address":"t1a","name":"coordinator","state":"live","status":"working"},
      {"address":"t2b","name":"card-a","parent":"t1a","state":"live","status":"blocked","turn":1},
      {"address":"devbox/t6x","name":"track-testing","parent":"t1a","state":"live","status":"working"},
      {"address":"devbox/t6y","name":"sub-vitest","parent":"devbox/t6x","state":"live","status":"done","turn":2},
      {"address":"t3c","name":"old","parent":"t1a","state":"finished"},
      {"address":"t4d","name":"loop","parent":"t4d","state":"live","status":"idle"},
      {"address":"t5e","name":"other","state":"live","status":"working"}
    ]}
    """

    func testBlockedPushLandsDirectlyInVerifiedHelper() {
        let helper = RemoteSessionTarget(manager: .hc, name: "t2b", hcCoreId: "core1", hcCreatedMs: 2,
                                         hcSession: "main", hcParent: "t1a")
        let tree = HerdrTreeStore()
        let rows = HcProvider.parseListJSON(listOutput)
        let blocked = HcStatusDetail(app: nil, state: "blocked", kind: "question", msg: nil, title: nil, progress: nil)
        tree.record(rows: rows, for: parent, serverID: "s1", source: .discoveryRead, startedEpoch: tree.beginEpoch(),
                    entries: [HcListEntry(target: helper, status: blocked, template: nil)])
        let registry = RegistrySnapshot(sessions: [OpenSession(id: "parent", serverID: "s1", title: "Parent", target: parent)])
        XCTAssertEqual(HerdrHelpersRouting.pushLanding(helper: helper, serverID: "s1", status: "attention",
                                                       store: tree, snapshot: registry), .direct(helper))
        XCTAssertEqual(HerdrHelpersRouting.pushLanding(helper: helper, serverID: "s2", status: "attention",
                                                       store: tree, snapshot: registry), .standard)
        tree.markStale(for: helper, serverID: "s1", startedEpoch: tree.beginEpoch())
        XCTAssertEqual(HerdrHelpersRouting.pushLanding(helper: helper, serverID: "s1", status: "attention",
                                                       store: tree, snapshot: registry),
                       .peek(HerdrHelperPeek(parentSessionID: "parent", helperAddress: "t2b")))
    }

    func testDonePushWithOpenParentKeepsParentAndPeek() {
        let helper = RemoteSessionTarget(manager: .hc, name: "t2b", hcCoreId: "core1", hcCreatedMs: 2,
                                         hcSession: "main", hcParent: "t1a")
        let registry = RegistrySnapshot(sessions: [OpenSession(id: "parent", serverID: "s1", title: "Parent", target: parent)])
        for status in ["completed", "failed"] {
            XCTAssertEqual(HerdrHelpersRouting.pushLanding(helper: helper, serverID: "s1", status: status,
                                                           store: HerdrTreeStore(), snapshot: registry),
                           .peek(HerdrHelperPeek(parentSessionID: "parent", helperAddress: "t2b")))
        }
    }

    func testBlockedPushHintAloneCannotVerifyBlocked() {
        let helper = RemoteSessionTarget(manager: .hc, name: "t2b", hcCoreId: "core1", hcCreatedMs: 2,
                                         hcSession: "main", hcParent: "t1a")
        let tree = HerdrTreeStore()
        let blockedRows = HcProvider.parseListJSON(listOutput)
        var workingRows = blockedRows
        if let index = workingRows.firstIndex(where: { $0.address == helper.name }) {
            workingRows[index].activity = "working"
        }
        let working = HcStatusDetail(app: nil, state: "working", kind: nil, msg: nil, title: nil, progress: nil)
        tree.record(rows: workingRows, for: parent, serverID: "s1", source: .discoveryRead, startedEpoch: tree.beginEpoch(),
                    entries: [HcListEntry(target: helper, status: working, template: nil)])
        tree.record(rows: blockedRows, for: parent, serverID: "s1", source: .pushHint, startedEpoch: tree.beginEpoch())
        let registry = RegistrySnapshot(sessions: [OpenSession(id: "parent", serverID: "s1", title: "Parent", target: parent)])
        XCTAssertEqual(HerdrHelpersRouting.pushLanding(helper: helper, serverID: "s1", status: "attention",
                                                       store: tree, snapshot: registry),
                       .peek(HerdrHelperPeek(parentSessionID: "parent", helperAddress: "t2b")))
    }

    func testExpectedHelperOnlyHidesTabOnItsComputer() {
        let helper = RemoteSessionTarget(manager: .hc, name: "t2b", hcCoreId: "core1", hcCreatedMs: 2,
                                         hcSession: "main", hcParent: "t1a")
        var tabs = HerdrHelperTabs()
        tabs.expect(helper, serverID: "s1")
        let registry = RegistrySnapshot(sessions: [
            OpenSession(id: "one", serverID: "s1", title: "One", target: helper),
            OpenSession(id: "two", serverID: "s2", title: "Two", target: helper),
        ])
        XCTAssertEqual(tabs.apply(registry).sessions.map(\.showOnHome), [false, true])
    }

    @MainActor
    func testClosingPeekPreservesFreshBadgeCount() async throws {
        let treeStore = HerdrTreeStore()
        let seeds = HerdrHelperSeedStore(treeStore: treeStore)
        let old = HcProvider.parseListJSON(#"{"terminals":[{"address":"t1a"}]}"#)
        seeds.record(old, for: parent, serverID: "s1")
        let connection = ScriptedHcConnection()
        let rpc = HerdrHelpersChainRPC(windows: false, session: "main", serverID: "s1", seeds: seeds) { connection }
        _ = try await rpcCall(rpc, "terminal.list", HcProvider.listParams())
        rpc.close()
        XCTAssertEqual(seeds.mode(for: parent, serverID: "s1"), .helpers(count: 2, blocked: 1, working: 1))
        XCTAssertEqual(treeStore.slot(for: parent, serverID: "s1"), .helpers(count: 2, blocked: 1, working: 1))
        XCTAssertEqual(connection.execCount, 1)
        XCTAssertEqual(connection.channel.requests.compactMap { $0["method"] as? String }, ["hello", "terminal.list"])
    }

    // MARK: criterion 4 — the attach check seeds the badge with 0 extra commands (OD-2)

    func testAttachCheckSeedsHelperBadgeAndChildBreadcrumbWithZeroExtraCommands() async throws {
        let connection = FakeChainConnection()
        let output = listOutput
        connection.execScript = { _ in (output, 0) }
        let seeds = HerdrHelperSeedStore()
        let changed = ExchangeRecorder()
        seeds.onChange = { key in changed.record(key, [:]) }

        let answer = try await ChainAttachTargetCheck(seeds: seeds).check(parent, on: connection, round: 1)
        XCTAssertEqual(answer, .present(parent))
        XCTAssertEqual(connection.commands, [try HcProvider.listCommand(session: "main")], "exactly 1 command, 0 extra")
        XCTAssertEqual(changed.calls.map(\.0), [HerdrHelperSeeds.hostKey(parent)])

        // Parent: 3 live descendants (2 children + 1 grandchild, ≤ 3 hops), 1 blocked, 1 working; finished,
        // self-loop and unrelated rows are not helpers.
        XCTAssertEqual(seeds.mode(for: parent),
                       .helpers(count: 3, blocked: 1, working: 1))

        // A federated child on the same host: the slot is the `[↩ coordinator]` breadcrumb; 1 blocked sibling.
        let child = RemoteSessionTarget(
            manager: .hc, name: "devbox/t6x", hcCoreId: "core1", hcCreatedMs: 2, hcSession: "main", hcParent: "t1a")
        XCTAssertEqual(seeds.mode(for: child),
                       .parentBreadcrumb(parentTitle: "coordinator", parentAddress: "t1a", blockedSiblings: 1))
        // A terminal with no helpers: `.none` (0 pt pill, ⋯ still offers Helpers). Another host: unknown (nil).
        let lonely = RemoteSessionTarget(manager: .hc, name: "t5e", hcCoreId: "core1", hcCreatedMs: 3, hcSession: "main")
        XCTAssertEqual(seeds.mode(for: lonely), HerdrHelperSlot.none)
        let elsewhere = RemoteSessionTarget(manager: .hc, name: "t1a", hcCoreId: "core9", hcCreatedMs: 1, hcSession: "main")
        XCTAssertNil(seeds.mode(for: elsewhere))
        // A gone answer seeds nothing new; a non-hc target is never asked (0 commands).
        let rex = RemoteSessionTarget(manager: .rex, name: "block")
        let quiet = FakeChainConnection()
        _ = try await ChainAttachTargetCheck(seeds: seeds).check(rex, on: quiet, round: 1)
        XCTAssertEqual(quiet.commands, [])
        XCTAssertNil(seeds.mode(for: rex))
    }

    // MARK: OD-5 — federated roots duplicating another saved computer are dropped on Home

    private func hcHost(core: String, terminals: String, machines: String = "[]") -> FakeChainConnection {
        let connection = FakeChainConnection()
        connection.execScript = { command in
            if command == "uname -s" { return ("Linux\n", 0) }
            if command == RemoteShellCapabilities.posixProbeCommand {
                return ("\(RemoteShellCapabilities.posixMarker)\n", 0)
            }
            if command == RemoteSessionDiscovery.posixCommand {
                return ("__SHINPHONY_REMOTE_TMUX__\n__SHINPHONY_REMOTE_ZELLIJ__\n__SHINPHONY_REMOTE_SCREEN__\n"
                    + "__SHINPHONY_REMOTE_BYOBU__\n", 0)
            }
            if command.contains("connect --session") {
                return ("{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"generation\":1,\"core\":{\"id\":\"\(core)\"},"
                    + "\"methods\":[\"terminal.list\",\"terminal.attach\"]}}\n"
                    + "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"terminals\":[\(terminals)],"
                    + "\"machines\":\(machines)}}\n", 0)
            }
            return ("", 1)
        }
        return connection
    }

    private func row(_ address: String, parent: String? = nil, created: Int) -> String {
        let parentField = parent.map { ",\"parent\":\"\($0)\"" } ?? ""
        return "{\"address\":\"\(address)\",\"name\":\"\(address)\",\"created_ms\":\(created),\"state\":\"live\","
            + "\"pid\":\(created),\"reason\":null\(parentField)}"
    }

    func testHomeDiscoveryDropsFederatedRootsThatDuplicateAnotherSavedComputerOD5() async throws {
        let mini = ServerProfile(id: "mini", name: "Mac mini", host: "mini.local", port: 22, username: "me")
        let devbox = ServerProfile(id: "devbox", name: "devbox", host: "devbox.local", port: 22, username: "me")
        let other = ServerProfile(id: "other", name: "Other", host: "other.local", port: 22, username: "me")
        // The Mac mini's herdr-core federates devbox (core-devbox) and "peer" (core-peer, not saved here).
        let miniHost = hcHost(core: "core-mini", terminals: [
            row("t2sh", created: 100),
            row("devbox/t77", parent: "t2sh", created: 101),      // cross-machine helper of a local parent
            row("devbox/t3b", created: 102),                      // federated root: devbox is saved → dropped
            row("devbox/t6x", parent: "devbox/t3b", created: 103), // its child: also devbox's → dropped
            row("peer/t9", created: 104),                          // federated root of an unsaved peer → shown
        ].joined(separator: ","), machines: "[{\"name\":\"devbox\",\"id\":\"core-devbox\"},"
            + "{\"name\":\"peer\",\"id\":\"core-peer\"}]")
        let homelabHost = hcHost(core: "core-devbox", terminals: [
            row("t3b", created: 102), row("t6x", parent: "t3b", created: 103),
        ].joined(separator: ","))
        let otherHost = hcHost(core: "core-other", terminals: row("t1", created: 5))
        let ensurer = RoutedEnsurer(["mini": miniHost, "devbox": homelabHost, "other": otherHost])
        let reads = HomeDiscoveryRead(ensurer: ensurer, pins: { _ in nil })
        await reads.keep(only: ["mini", "devbox", "other"]) // the saved computers

        // Mac mini read first: devbox's core id is not known yet, so federated roots stay off Home (nil = status quo).
        _ = await reads.read(mini)
        var names = Set(await reads.discovered["mini"]?.targets.map(\.name) ?? [])
        XCTAssertEqual(names, ["t2sh", "devbox/t77"], "unknown peers: no federated root before every computer is read")

        // devbox read: its core id is now known; the Mac mini's list is recomputed without another SSH command.
        let miniCommands = miniHost.commands.count
        _ = await reads.read(devbox)
        _ = await reads.read(other)
        XCTAssertEqual(miniHost.commands.count, miniCommands, "OD-5 recompute: 0 extra commands on the Mac mini")
        names = Set(await reads.discovered["mini"]?.targets.map(\.name) ?? [])
        XCTAssertEqual(names, ["t2sh", "devbox/t77", "peer/t9"],
                       "devbox/t3b + devbox/t6x are listed under devbox itself; peer/t9 has no other home")
        let homelabNames = Set(await reads.discovered["devbox"]?.targets.map(\.name) ?? [])
        XCTAssertEqual(homelabNames, ["t3b", "t6x"])
        let known = await reads.knownCoreIds
        XCTAssertEqual(known, ["mini": "core-mini", "devbox": "core-devbox", "other": "core-other"])

        // Forgetting devbox (deleted computer) brings its federated roots back under the Mac mini.
        await reads.keep(only: ["mini", "other"])
        names = Set(await reads.discovered["mini"]?.targets.map(\.name) ?? [])
        XCTAssertEqual(names, ["t2sh", "devbox/t77", "devbox/t3b", "devbox/t6x", "peer/t9"])
    }

    // MARK: criterion 4 — Open Terminal keeps Home quiet (OD-3) and the child returns in 1 tap

    private func session(_ id: String, _ target: RemoteSessionTarget?, server: String = "mini") -> OpenSession {
        OpenSession(id: id, serverID: server, title: id, target: target, status: .connected)
    }

    func testHelperJumpOpensUnpinnedHelperOffHomeAndReturnsToItsParent() {
        let parentTarget = RemoteSessionTarget(manager: .hc, name: "t2sh", hcCoreId: "core1", hcCreatedMs: 1)
        let helper = RemoteSessionTarget(
            manager: .hc, name: "devbox/t76", hcCoreId: "core1", hcCreatedMs: 2, hcParent: "t2sh")
        var pinnedHelper = helper
        pinnedHelper.hcPinned = true
        XCTAssertTrue(HerdrHelperTabs.opensOffHome(helper))
        XCTAssertFalse(HerdrHelperTabs.opensOffHome(pinnedHelper), "Pin to Home flips showOnHome back")
        XCTAssertFalse(HerdrHelperTabs.opensOffHome(parentTarget), "a root is a real workspace")

        var tabs = HerdrHelperTabs()
        let registry = RegistrySnapshot(sessions: [
            session("P", parentTarget), session("H", helper), session("X", nil),
        ], activeID: "H")
        tabs.opened(child: "H", target: helper, parent: "P")
        let shown = tabs.apply(registry)
        XCTAssertEqual(shown.sessions.map(\.showOnHome), [true, false, true], "helper tab is off Home")
        XCTAssertEqual(registry.sessions.map(\.showOnHome), [true, true, true], "the registry is untouched")
        XCTAssertEqual(HomeTree.recentCandidates(snapshot: shown, tree: ConversationTree(machines: []),
                                                 needsYouIds: []).map(\.serverId).count, 2,
                       "Continue Working never shows the helper tab")

        // [↩ Parent]: explicit parent first, else the open tab whose address is the helper's parent (same core).
        XCTAssertEqual(tabs.parent(of: "H", in: registry), "P")
        XCTAssertEqual(HerdrHelperTabs().parent(of: "H", in: registry), "P", "found by hcParent address")
        let otherCore = RemoteSessionTarget(manager: .hc, name: "t2sh", hcCoreId: "core9", hcCreatedMs: 1)
        XCTAssertNil(HerdrHelperTabs().parent(of: "H", in: RegistrySnapshot(sessions: [
            session("P9", otherCore), session("H", helper),
        ])), "another computer's t2sh is not this helper's parent")
        XCTAssertNil(tabs.parent(of: "P", in: registry), "a root has no parent")
        XCTAssertEqual(tabs.breadcrumb(for: "H", in: registry, blockedSiblings: 1),
                       .parentBreadcrumb(parentTitle: "P", parentAddress: "t2sh", blockedSiblings: 1))

        // Pinning the helper later puts it back on Home; closing it forgets it.
        var pinnedRegistry = registry
        pinnedRegistry.sessions[1].target = pinnedHelper
        XCTAssertEqual(tabs.apply(pinnedRegistry).sessions.map(\.showOnHome), [true, true, true])
        tabs.prune(keeping: ["P", "X"])
        XCTAssertEqual(tabs.apply(registry).sessions.map(\.showOnHome), [true, true, true])
        XCTAssertNil(tabs.explicitParent(of: "H"))
    }

    // MARK: §1.4.3 — a Needs You tap on a helper of an open parent peeks instead of opening a tab

    func testNeedsYouTapOnAHelperOfAnOpenParentPeeksPreselectedOverTheParent() {
        let parentTarget = RemoteSessionTarget(manager: .hc, name: "t2sh", hcCoreId: "core1", hcCreatedMs: 1)
        let helper = RemoteSessionTarget(
            manager: .hc, name: "devbox/t76", hcCoreId: "core1", hcCreatedMs: 2, hcParent: "t2sh")
        let registry = RegistrySnapshot(sessions: [session("P", parentTarget)], activeID: "P")
        XCTAssertEqual(HerdrHelpersRouting.peek(helper: helper, serverID: "mini", snapshot: registry),
                       HerdrHelperPeek(parentSessionID: "P", helperAddress: "devbox/t76"))
        XCTAssertNil(HerdrHelpersRouting.peek(helper: helper, serverID: "other", snapshot: registry), "other computer")
        XCTAssertNil(HerdrHelpersRouting.peek(helper: parentTarget, serverID: "mini", snapshot: registry), "not a helper")
        XCTAssertNil(HerdrHelpersRouting.peek(helper: helper, serverID: "mini", snapshot: RegistrySnapshot()),
                     "parent not open: the usual open path")
        let both = RegistrySnapshot(sessions: [session("P", parentTarget), session("H", helper)], activeID: "P")
        XCTAssertNil(HerdrHelpersRouting.peek(helper: helper, serverID: "mini", snapshot: both),
                     "the helper has its own tab: focus it")
    }

    // MARK: §3.1 — the poller's RPC over a chain connection

    @MainActor
    func testChainRPCDeliversOnMainNeverSendsCallerAndCancelDropsTheReply() async throws {
        let recorder = ExchangeRecorder()
        let rpc = HerdrHelpersChainRPC { method, params in
            recorder.record(method, params.value)
            if method == "terminal.read" { try await Task.sleep(nanoseconds: 200_000_000) }
            return HerdrRPCPayload(["ok": method])
        }
        let readParams = try HcProvider.readParams(address: "devbox/t76")
        XCTAssertNil(readParams["caller"])

        let listed = expectation(description: "list reply")
        var listReply: [String: Any]?
        var onMain = false
        _ = rpc.call("terminal.list", params: HcProvider.listParams()) { result in
            onMain = Thread.isMainThread
            listReply = try? result.get()
            listed.fulfill()
        }
        await fulfillment(of: [listed], timeout: 2)
        XCTAssertTrue(onMain, "completion on the main queue (the poller is main-confined)")
        XCTAssertEqual(listReply?["ok"] as? String, "terminal.list")

        var lateReply = 0
        let cancel = rpc.call("terminal.read", params: readParams) { _ in lateReply += 1 }
        try await Task.sleep(nanoseconds: 50_000_000)
        cancel.cancel()
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(lateReply, 0, "a cancelled call never completes")
        let calls = recorder.calls
        XCTAssertEqual(calls.map(\.0), ["terminal.list", "terminal.read"])
        XCTAssertEqual(calls.last?.1["terminal"] as? String, "devbox/t76")
        XCTAssertFalse(calls.contains { $0.1["caller"] != nil }, "M-HC-CALLER: no caller on any call")
    }

    // MARK: #913 PR 3 — one multiplexed `hc connect` for polls and commands

    @MainActor
    func testStreamRPCSharesOneHcConnectAndMapsSendInterruptKillRemove() async throws {
        let connection = ScriptedHcConnection()
        let rpc = HerdrHelpersChainRPC(windows: false, session: "default", socket: nil) { connection }
        XCTAssertTrue(rpc.capabilities.isEmpty, "nothing mutating before the first hello")

        let listed = try await rpcCall(rpc, "terminal.list", HcProvider.listParams())
        XCTAssertNotNil(listed["terminals"])
        XCTAssertEqual(rpc.capabilities.contains("terminal.kill"), true)
        _ = try await rpcCall(rpc, "terminal.read", try HcProvider.readParams(address: "t36k"))

        // Quick Send: wait:false on the wire; `blocked` is its own result; Send Anyway sends force:true.
        let blocked = await command { rpc.send(address: "t36k", text: "hi", force: false, completion: $0) }
        XCTAssertEqual(blocked, .blocked)
        let forced = await command { rpc.send(address: "t36k", text: "hi", force: true, completion: $0) }
        XCTAssertEqual(forced, .ok(nil))
        let stopped = await command { rpc.interrupt(address: "t36k", completion: $0) }
        XCTAssertEqual(stopped, .ok("stopped"))
        let killed = await command { rpc.kill(address: "t36k", completion: $0) }
        XCTAssertEqual(killed, .ok(nil))
        let removed = await command { rpc.remove(address: "t3aa", completion: $0) }
        XCTAssertEqual(removed, .ok(nil))
        let invalid = await command { rpc.kill(address: "t36k; reboot", completion: $0) }
        XCTAssertEqual(invalid, .failed("That helper address is not valid."))

        XCTAssertEqual(connection.execCount, 1, "exactly one hc connect for 2 polls and 5 commands")
        let requests = connection.channel.requests
        XCTAssertEqual(requests.filter { $0["method"] as? String == "hello" }.count, 1)
        XCTAssertEqual(requests.compactMap { $0["method"] as? String },
                       ["hello", "terminal.list", "terminal.read", "terminal.send", "terminal.send",
                        "terminal.interrupt", "terminal.kill", "terminal.rm"])
        let sends = requests.filter { $0["method"] as? String == "terminal.send" }.compactMap { $0["params"] as? [String: Any] }
        XCTAssertEqual(sends.map { $0["wait"] as? Bool }, [false, false])
        XCTAssertEqual(sends.map { $0["force"] as? Bool }, [false, true])
        XCTAssertFalse(requests.contains { ($0["params"] as? [String: Any])?["caller"] != nil })

        rpc.close()
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertGreaterThanOrEqual(connection.channel.closedCount, 1, "close() tears the stream down")
    }

    @MainActor
    private func rpcCall(_ rpc: HerdrHelpersChainRPC, _ method: String, _ params: [String: Any]) async throws
        -> [String: Any] {
        let done = expectation(description: method)
        var result: Result<[String: Any], Error>?
        _ = rpc.call(method, params: params) { result = $0; done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
        return try XCTUnwrap(result).get()
    }

    @MainActor
    private func command(_ start: (@escaping (HerdrHelperCommandResult) -> Void) -> Void) async -> HerdrHelperCommandResult? {
        let done = expectation(description: "command")
        var result: HerdrHelperCommandResult?
        start { result = $0; done.fulfill() }
        await fulfillment(of: [done], timeout: 5)
        return result
    }
}

/// A chain connection whose `exec` hands out one live, scripted `hc connect` channel.
private final class ScriptedHcConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [], target: Hop(scope: .target, host: "studio.example", port: 22, username: "me",
                               credential: .password(credentialID: "s1")),
        route: .directTCPIP)
    let channel = ScriptedHcChannel()
    private let lock = NSLock()
    private var execs = 0
    var execCount: Int { lock.withLock { execs } }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { channel }
    func exec(_ command: String) async throws -> any ByteChannel {
        lock.withLock { execs += 1 }
        return channel
    }
    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { channel }
    func openSFTPStream() async throws -> any ByteChannel { channel }
    func close() async {}
}

/// herdr-core's end of `hc connect`: answers each JSON-RPC line written to it.
final class ScriptedHcChannel: ByteChannel, @unchecked Sendable {
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let outContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let errContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let lock = NSLock()
    private var _requests: [[String: Any]] = []
    private var _closed = 0
    private var pending = Data()
    private let listRows: [[String: Any]]

    init(listRows: [[String: Any]] = [
        ["address": "t1a", "state": "live", "created_ms": 1],
        ["address": "peer/t2", "state": "live", "created_ms": 2, "parent": "t1a", "status": ["state": "working"]],
        ["address": "t3", "state": "live", "created_ms": 3, "parent": "t1a", "status": ["state": "blocked"]]
    ]) {
        self.listRows = listRows
        var out: AsyncThrowingStream<Data, any Error>.Continuation!
        var err: AsyncThrowingStream<Data, any Error>.Continuation!
        output = AsyncThrowingStream { out = $0 }
        errors = AsyncThrowingStream { err = $0 }
        outContinuation = out
        errContinuation = err
    }

    var requests: [[String: Any]] { lock.withLock { _requests } }
    var closedCount: Int { lock.withLock { _closed } }

    func write(_ data: Data) async throws {
        let lines = lock.withLock { () -> [Data] in
            pending.append(data)
            var lines: [Data] = []
            while let newline = pending.firstIndex(of: 0x0a) {
                lines.append(Data(pending[..<newline]))
                pending = Data(pending[pending.index(after: newline)...])
            }
            return lines
        }
        for line in lines {
            guard let request = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            lock.withLock { _requests.append(request) }
            reply(to: request)
        }
    }

    private func reply(to request: [String: Any]) {
        let id = request["id"] as? Int ?? 0
        let params = request["params"] as? [String: Any] ?? [:]
        var line: [String: Any] = ["jsonrpc": "2.0", "id": id]
        switch request["method"] as? String {
        case "hello":
            line["result"] = ["generation": 1, "core": ["id": "core1"], "methods": [
                "terminal.list", "terminal.attach", "terminal.read", "terminal.send", "terminal.interrupt", "terminal.kill",
                "terminal.rm", "terminal.label"]]
        case "terminal.send" where params["force"] as? Bool != true:
            line["error"] = ["code": -32000, "message": "blocked on a prompt", "data": ["kind": "blocked"]]
        case "terminal.interrupt":
            line["result"] = ["outcome": "stopped"]
        case "terminal.list":
            line["result"] = ["terminals": listRows]
        default:
            line["result"] = ["ok": true]
        }
        guard var data = try? JSONSerialization.data(withJSONObject: line) else { return }
        data.append(0x0a)
        outContinuation.yield(data)
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? { 0 }
    func close() async {
        lock.withLock { _closed += 1 }
        outContinuation.finish()
        errContinuation.finish()
    }
}

private final class ExchangeRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [(String, [String: Any])] = []
    var calls: [(String, [String: Any])] { lock.withLock { _calls } }
    func record(_ method: String, _ params: [String: Any]) { lock.withLock { _calls.append((method, params)) } }
}

/// One connection per computer, chosen by the ensure role's computer.
private final class RoutedEnsurer: ConnectionEnsurer, @unchecked Sendable {
    private let connections: [String: FakeChainConnection]
    init(_ connections: [String: FakeChainConnection]) { self.connections = connections }

    func ensureConnected(_ target: EnsureTarget, intent: ConnectIntent, entry: EnsureEntry) async -> EnsureOutcome {
        guard let serverID = target.role.serverID else { return .cancelled }
        guard let connection = connections[serverID] else { return .cancelled }
        return .connected(EnsuredConnection(connection: connection, attach: nil, reused: false))
    }
    func disconnect(_ targetID: String) async {}
    func connectionEnded(_ targetID: String) async {}
}
