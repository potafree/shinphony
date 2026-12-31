import Foundation
import ShinAuth
import ShinModels
import XCTest
@testable import ShinPairing

let oldHash = "a7cf0000000000000000000000000000000000000000000000000000000000a7"
let newHash = "b8d0000000000000000000000000000000000000000000000000000000000b8d"

/// One host's Hook as `status` and `check-update` report it. An update renames the binary and leaves the old one on
/// disk, like the real self-update (the Dart `_FakeHook` and `ModelHook`).
final class FakeHook: HookShell, @unchecked Sendable {
    struct State {
        var sequence: Int
        var executable = oldHash
        var installed: String? = oldHash
        var statusExit: Int32 = 0
        var updateExit: Int32 = 0
        var statusThrows = false
        var commands: [String] = []
        var discoverRuns = 0
        var updateAttempted = false
    }

    private let lock = NSLock()
    private var state: State
    private let gate = Gate()

    init(sequence: Int, _ configure: (inout State) -> Void = { _ in }) {
        state = State(sequence: sequence)
        configure(&state)
    }

    func with<T>(_ body: (inout State) throws -> T) rethrows -> T { try lock.withLock { try body(&state) } }
    var commands: [String] { with { $0.commands } }
    func count(_ needle: String) -> Int { commands.filter { $0.contains(needle) }.count }
    func holdUpdate() async { await gate.close() }
    func releaseUpdate() async { await gate.open() }

    func run(_ command: String, input: String?) async throws -> HookShellResult {
        let isMin = command.contains("check-update --min-sequence")
        lock.withLock { state.commands.append(command) }
        if command.contains("ls -1t") {
            return with { $0.discoverRuns += 1; return ok($0.installed ?? "") }
        }
        if isMin {
            with { $0.updateAttempted = true }
            await gate.wait()
        }
        if command.contains("check-update") {
            return with { state in
                if state.updateExit != 0 { return HookShellResult(code: state.updateExit, output: "refused", error: "") }
                state.sequence = HookInventory.minimumSequence
                state.executable = newHash
                state.installed = newHash
                return ok("{}")
            }
        }
        return try with { state in
            if state.statusThrows { throw HookShellError.connection }
            if state.statusExit != 0 { return HookShellResult(code: state.statusExit, output: "", error: "") }
            return ok(#"{"releaseSequence":\#(state.sequence),"executable":"/home/me/.shinphony-agent/shinphony-hook-\#(state.executable)"}"#)
        }
    }

    func upload(_ path: String, _ bytes: Data) async throws { throw HookShellError.readOnly }
}

actor Gate {
    private var closed = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func close() { closed = true }
    func open() {
        closed = false
        waiters.forEach { $0.resume() }
        waiters.removeAll()
    }
    func wait() async {
        guard closed else { return }
        await withCheckedContinuation { waiters.append($0) }
    }
}

final class Outcomes: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [HookCheckOutcome] = []
    func add(_ value: HookCheckOutcome) { lock.withLock { values.append(value) } }
    var all: [String] { lock.withLock { values.map(\.rawValue) } }
}

/// hook_connection_check_test.dart (plan F1).
final class HookConnectionCheckTests: XCTestCase {
    func registry(_ binary: String = oldHash, platform: String = "posix", empty: Bool = false) -> MemoryHookRegistry {
        MemoryHookRegistry(empty ? [:] : ["host-1": HookRegistryRow(binary: binary, profile: "profile-1", platform: platform)])
    }

    func check(_ hook: FakeHook, _ registry: MemoryHookRegistry, outcomes: Outcomes = Outcomes(), board: HookUpdateBoard = HookUpdateBoard(),
               onUpdating: (@Sendable (Bool) -> Void)? = nil, profile: (@Sendable () async throws -> String?)? = nil) -> HookConnectionCheck {
        HookConnectionCheck(hostId: "host-1", shell: hook, registry: registry, board: board, record: outcomes.add,
                            onUpdating: onUpdating, installationProfile: profile)
    }

    func testAStaleRegistryHashIsAdoptedBeforeInventoryIsRead() async {
        let registry = self.registry()
        let hook = FakeHook(sequence: HookInventory.minimumSequence) { $0.executable = newHash }
        let state = await check(hook, registry).inspect()
        XCTAssertEqual(state?.binary, newHash)
        XCTAssertEqual(state?.updated, false)
        let saves = await registry.saves
        XCTAssertEqual(saves, [newHash])
        XCTAssertFalse(hook.with { $0.updateAttempted })
    }

    func testAnOldSequenceInstallsOncePerConnectionAndRereadsTheBinary() async {
        let registry = self.registry()
        let hook = FakeHook(sequence: 2_026_111_501)
        let check = self.check(hook, registry)
        let state = await check.run()
        XCTAssertTrue(hook.with { $0.updateAttempted })
        XCTAssertEqual(state?.updated, true)
        XCTAssertEqual(state?.binary, newHash)
        XCTAssertEqual(hook.count("check-update --min-sequence"), 1)
        let again = await check.inspect()
        XCTAssertEqual(again?.binary, newHash)
        XCTAssertEqual(again?.updated, true)
        _ = await check.updateIfOld(again!)
        XCTAssertEqual(hook.count("check-update --min-sequence"), 1)
    }

    func testACurrentHookOnACurrentBinaryRunsNothing() async {
        let registry = self.registry(newHash)
        let hook = FakeHook(sequence: HookInventory.minimumSequence) { $0.executable = newHash }
        let state = await check(hook, registry).run()
        XCTAssertEqual(state?.binary, newHash)
        XCTAssertEqual(state?.updated, false)
        XCTAssertFalse(hook.with { $0.updateAttempted })
        let saves = await registry.saves
        XCTAssertTrue(saves.isEmpty)
    }

    func testARejectedMinSequenceFallsBackToThePlainCheckUpdate() async {
        let hook = FakeHook(sequence: 2_026_111_501) { $0.updateExit = 1 }
        let state = await check(hook, registry()).run()
        XCTAssertEqual(hook.count("check-update --min-sequence"), 1)
        XCTAssertEqual(hook.commands.filter { $0.contains("check-update") && !$0.contains("--min-sequence") }.count, 1)
        XCTAssertNotNil(state)
    }

    func testEveryFailureIsQuietNoStatusNoException() async {
        let registry = self.registry()
        for hook in [FakeHook(sequence: 1) { $0.statusThrows = true }, FakeHook(sequence: 1) { $0.statusExit = 1 }] {
            let state = await check(hook, registry).run()
            XCTAssertNil(state)
            XCTAssertFalse(hook.with { $0.updateAttempted })
        }
        let saves = await registry.saves
        XCTAssertTrue(saves.isEmpty)
    }

    func testNoRegistryRowDiscoversTheHookOnTheOpenConnection() async {
        let registry = self.registry(empty: true)
        let hook = FakeHook(sequence: 2_026_111_501)
        let outcomes = Outcomes()
        let state = await check(hook, registry, outcomes: outcomes).run()
        XCTAssertEqual(hook.commands.first, HookBinary.discoveryCommand)
        XCTAssertEqual(hook.with { $0.discoverRuns }, 1)
        XCTAssertEqual(hook.count("status"), 2, "status before the update and after it")
        XCTAssertTrue(hook.with { $0.updateAttempted })
        XCTAssertEqual(state?.binary, newHash)
        let saves = await registry.saves
        XCTAssertTrue(saves.isEmpty, "a row without this device profile cannot address the helper")
        XCTAssertEqual(outcomes.all, ["discovered", "updating", "updated"])
    }

    func testADiscoveredCurrentHookIsUsedWithoutARegistryWrite() async {
        let registry = self.registry(empty: true)
        let hook = FakeHook(sequence: HookInventory.minimumSequence) { $0.executable = newHash }
        let outcomes = Outcomes()
        let state = await check(hook, registry, outcomes: outcomes).run()
        XCTAssertEqual(state?.binary, newHash)
        XCTAssertEqual(state?.updated, false)
        XCTAssertFalse(hook.with { $0.updateAttempted })
        let saves = await registry.saves
        XCTAssertTrue(saves.isEmpty)
        XCTAssertEqual(outcomes.all, ["discovered", "current"])
    }

    func testADiscoveredHookIsSavedWhenTheAppCanNameTheProfile() async {
        let registry = self.registry(empty: true)
        let hook = FakeHook(sequence: HookInventory.minimumSequence) { $0.executable = newHash }
        let state = await check(hook, registry, profile: { "profile-9" }).run()
        XCTAssertEqual(state?.binary, newHash)
        let saves = await registry.saves
        let row = await registry.read("host-1")
        XCTAssertEqual(saves, [newHash])
        XCTAssertEqual(row?.profile, "profile-9")
        XCTAssertEqual(row?.binary, newHash)
    }

    func testAHostWithNoHookAtAllIsQuiet() async {
        let registry = self.registry(empty: true)
        let hook = FakeHook(sequence: 1) { $0.installed = nil }
        let outcomes = Outcomes()
        let state = await check(hook, registry, outcomes: outcomes).run()
        XCTAssertNil(state)
        XCTAssertEqual(hook.commands, [HookBinary.discoveryCommand])
        let saves = await registry.saves
        XCTAssertTrue(saves.isEmpty)
        XCTAssertEqual(outcomes.all, ["no-registry"])
    }

    func testADiscoveredHookThatRefusesStatusSaysSoOnce() async {
        let hook = FakeHook(sequence: 1) { $0.statusExit = 1 }
        let outcomes = Outcomes()
        let state = await check(hook, registry(empty: true), outcomes: outcomes).run()
        XCTAssertNil(state)
        XCTAssertFalse(hook.with { $0.updateAttempted })
        XCTAssertEqual(outcomes.all, ["discovered", "status-failed"])
    }

    func testAWindowsOrRevokedPairingIsNotChecked() async {
        let windows = registry(platform: "windows")
        let revoked = MemoryHookRegistry(["host-1": HookRegistryRow(binary: oldHash, profile: "profile-1", revoked: true)])
        let hook = FakeHook(sequence: 1)
        let first = await check(hook, windows).run()
        let second = await check(hook, revoked).run()
        XCTAssertNil(first)
        XCTAssertNil(second)
        XCTAssertTrue(hook.commands.isEmpty)
    }

    func testTheRowSaysUpdatingHookOnlyWhileTheInstallRuns() async {
        let hook = FakeHook(sequence: 2_026_111_501)
        await hook.holdUpdate()
        let board = HookUpdateBoard()
        let seen = LockedList()
        let check = self.check(hook, registry(), board: board, onUpdating: { seen.append($0 ? "true" : "false") })
        let running = Task { await check.run() }
        let showing = await eventually { await board.updating == ["host-1"] }
        XCTAssertTrue(showing)
        await hook.releaseUpdate()
        _ = await running.value
        let after = await board.updating
        XCTAssertTrue(after.isEmpty)
        XCTAssertEqual(seen.items, ["true", "false"])
    }

    // R11: a running daemon is not a paired notification path.
    func testDaemonRunningIsNotNotificationsPaired() async throws {
        let host = FakeHookDaemonHost { $0.running = true; $0.paired = false }
        let client = FakeNotificationClient()
        let installer = HookInstaller(shell: host, client: client, registry: MemoryHookRegistry(["h": HookRegistryRow(binary: hash64("c"), profile: "p")]),
                                      privacy: MemoryPrivacyStore(), source: .package({ _ in Data([1, 2, 3]) }))
        let message = try await installer.install(HookInstallRequest(hostId: "h", checkOnly: true))
        XCTAssertTrue(message?.contains("The local service is running. Notification delivery is not verified.") == true)
        XCTAssertFalse(message?.lowercased().contains("paired") == true)
        XCTAssertEqual(client.pairs, 0, "a check never pairs")
        XCTAssertFalse(host.commands.contains { $0.contains("'pair'") })
    }
}

func hash64(_ letter: Character) -> String { String(repeating: letter, count: 64) }
