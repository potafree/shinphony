import AppCore
import AppWiring
import FilesUI
import Foundation
import Inventory
import Sessions
import SettingsUI
import ShinConnect
import ShinFiles
import ShinKit
import ShinKitTesting
import ShinModels
import ShinPairing
import ShinPlatform
import ShinStore
import XCTest

private final class FastWiringFakeConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [],
        target: Hop(scope: .target, host: "host.example", port: 22, username: "dev", credential: .password(credentialID: "s1")),
        route: .directTCPIP
    )
    private let lock = NSLock()
    private var _commands: [String] = []
    private let handler: @Sendable (String) -> (code: Int32, output: String)

    var commands: [String] { lock.withLock { _commands } }

    init(handler: @escaping @Sendable (String) -> (code: Int32, output: String)) {
        self.handler = handler
    }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel { FakeByteChannel() }

    func exec(_ command: String) async throws -> any ByteChannel {
        lock.withLock { _commands.append(command) }
        let reply = handler(command)
        let channel = FakeByteChannel()
        channel.exitCode = reply.code
        if !reply.output.isEmpty { channel.emit(reply.output) }
        channel.end()
        return channel
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel { FakeByteChannel() }
    func openSFTPStream() async throws -> any ByteChannel { FakeByteChannel() }
    func close() async {}
}

private actor FakeKeepAliveNotifier: BackgroundKeepAliveNotifying {
    private(set) var warnings: [(String, String)] = []
    private(set) var cleared = 0

    func showBackgroundExpiryWarning(title: String, body: String) async {
        warnings.append((title, body))
    }

    func clearBackgroundExpiryWarning() async {
        cleared += 1
    }
}

private actor RecordingKeepAliveSleeper: BackgroundKeepAliveSleeping {
    private(set) var requests: [TimeInterval] = []

    func sleep(seconds: TimeInterval) async { requests.append(seconds) }
}

@MainActor
private final class RecordingFrameRateTarget: TerminalFrameRateTarget {
    var applied: [TerminalFrameRateSetting] = []
    func applyTerminalFrameRate(_ setting: TerminalFrameRateSetting) { applied.append(setting) }
}

private final class RecordingRevoker: DeviceKeyRevoking, @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [DeviceKeyRevokeRequest] = []
    var outcome: Result<Void, Error> = .success(())

    var requests: [DeviceKeyRevokeRequest] { lock.withLock { _requests } }

    func revoke(_ request: DeviceKeyRevokeRequest) async throws {
        lock.withLock { _requests.append(request) }
        try outcome.get()
    }
}

private actor FakeHookStatusOps: HookHostStatusOperating {
    var checkCount = 0
    var installCount = 0
    var checkResult: HookStatus = HookStatus(.updateAvailable, running: 1, latest: 2, setupSupported: true)
    var installResult: HookStatus = HookStatus(.ready, running: 2, latest: 2, setupSupported: true)

    func checkHookStatus(hostId: String) async throws -> HookStatus {
        checkCount += 1
        return checkResult
    }

    func installHookStatus(hostId: String, progress: @escaping HookInstaller.Progress) async throws -> HookStatus {
        installCount += 1
        progress("Installing Hook…")
        return installResult
    }
}

private final class FakeCreationRemoteBackend: RemoteDirectoryBackend, TransferBackend, RemoteEntryCreationBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var _createdFiles: [String] = []
    private var _createdDirs: [String] = []

    var createdFiles: [String] { lock.withLock { _createdFiles } }
    var createdDirs: [String] { lock.withLock { _createdDirs } }

    func realPath(_ path: String) async throws -> String { path }
    func listRaw(_ path: String) async throws -> [RawDirectoryEntry] { [] }
    func remoteFileExists(_ path: String) async throws -> Bool { false }
    func uploadChunks(to path: String, chunks: AsyncThrowingStream<Data, Error>, replaceExisting: Bool, progress: @escaping @Sendable (Int) -> Void) async throws {}
    func downloadChunks(from path: String) async throws -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { $0.finish() }
    }
    func createFile(at path: String) async throws {
        lock.withLock { _createdFiles.append(path) }
    }
    func createDirectory(at path: String) async throws {
        lock.withLock { _createdDirs.append(path) }
    }
}

final class AppWiringFastTests: XCTestCase {
    private let studio = ServerProfile(id: "s1", name: "Studio", host: "studio.example", port: 22, username: "dev")
    private let lab = ServerProfile(id: "s2", name: "Lab", host: "192.0.2.5", port: 2222, username: "ops")

    // MARK: 1. Home history routing, pin/unpin wiring, TreePolling asksToConnect

    func testHistorySelectionRoutesToHistoryTargetAndRejectsUnknownServer() {
        let finished = RemoteSessionTarget(
            manager: .hc, name: "t9", directory: "/srv/app", hcState: "finished",
            hcFinishedMs: 1_763_531_500_000, hcExitCode: 0, hcReason: "exited", hcTitle: "Build release"
        )
        let tree = ConversationTree.build([
            MachineTreeInput(server: studio, connected: true, discovered: [finished]),
        ])
        let selection = ConversationTree.makeHistorySelection(serverId: "s1", address: "t9")
        let route = HomeRouting.route(selection: selection, tree: tree, sessions: [], servers: [studio])
        XCTAssertEqual(route, .history(HomeHistorySelection(
            serverID: "s1", address: "t9", title: "app", directory: "/srv/app",
            space: nil, exitCode: 0, reason: "exited", hcSession: "default", hcSocket: nil, hcWindows: false
        )))
        let unknownServerRoute = HomeRouting.route(selection: selection, tree: tree, sessions: [], servers: [lab])
        XCTAssertEqual(unknownServerRoute, .none)
    }

    func testHistorySelectionPrefersHcNameThenSpaceNeverHcTitle() {
        let named = RemoteSessionTarget(
            manager: .hc, name: "t10", directory: "/srv/app", hcSpace: "Shinphony", hcState: "finished",
            hcFinishedMs: 1_763_531_600_000, hcExitCode: 0, hcReason: "exited",
            hcTitle: "Codex — Auto", hcName: "release-prep"
        )
        let unnamed = RemoteSessionTarget(
            manager: .hc, name: "t11", directory: "/srv/app", hcSpace: "Shinphony", hcState: "finished",
            hcFinishedMs: 1_763_531_700_000, hcExitCode: 0, hcReason: "exited",
            hcTitle: "Codex — Auto"
        )
        let tree = ConversationTree.build([
            MachineTreeInput(server: studio, connected: true, discovered: [named, unnamed]),
        ])
        XCTAssertEqual(
            HomeRouting.route(selection: ConversationTree.makeHistorySelection(serverId: "s1", address: "t10"), tree: tree, sessions: [], servers: [studio]),
            .history(HomeHistorySelection(
                serverID: "s1", address: "t10", title: "release-prep", directory: "/srv/app",
                space: "Shinphony", exitCode: 0, reason: "exited", hcSession: "default", hcSocket: nil, hcWindows: false
            ))
        )
        XCTAssertEqual(
            HomeRouting.route(selection: ConversationTree.makeHistorySelection(serverId: "s1", address: "t11"), tree: tree, sessions: [], servers: [studio]),
            .history(HomeHistorySelection(
                serverID: "s1", address: "t11", title: "Shinphony", directory: "/srv/app",
                space: "Shinphony", exitCode: 0, reason: "exited", hcSession: "default", hcSocket: nil, hcWindows: false
            ))
        )
    }

    func testHomeHerdrSetPinnedAndReadHistoryExecuteOverEnsuredConnection() async throws {
        let connection = FastWiringFakeConnection { command in
            if command.contains("connect --session") {
                return (0,
                    "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"generation\":1,\"core\":{\"id\":\"core1\"},"
                    + "\"methods\":[\"terminal.label\"]}}\n"
                    + "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"address\":\"t7\",\"name\":\"agent\","
                    + "\"created_ms\":100,\"state\":\"live\",\"pid\":42,\"reason\":null,\"labels\":{\"herdr.pinned\":\"1\"}}}\n"
                )
            }
            if command.contains("read --lines") {
                return (0, "line 1\nline 2\n")
            }
            return (1, "")
        }
        let ensurer = FakeEnsurer { .connected(EnsuredConnection(connection: connection, attach: nil, reused: false)) }
        let target = try await HomeHerdrActions.setPinned(
            server: studio, address: "t7", pinned: true, ensurer: ensurer, pins: { _ in nil }
        )
        XCTAssertEqual(target.name, "t7")
        XCTAssertEqual(target.hcPinned, true)

        let selection = HomeHistorySelection(serverID: "s1", address: "t9", title: "Run", directory: "/tmp")
        let output = try await HomeHerdrActions.readHistory(
            server: studio, selection: selection, lines: 200, ensurer: ensurer, pins: { _ in nil }
        )
        XCTAssertEqual(output, "line 1\nline 2\n")
        XCTAssertTrue(connection.commands.contains { $0.contains("read --lines") && $0.contains("t9") })
    }

    func testTreePollLoopForwardsAsksToConnectAndSkipsPromptingServers() async {
        let polled = Recorder<String>()
        let pool = DiscoveryPool(
            open: { server, _ in
                await polled.add(server.id)
                return FakeDiscoverySession()
            },
            idleTimeout: .zero
        )
        let loop = TreePollLoop(pool: pool)
        let reads = await loop.tick(
            servers: [studio, lab],
            snapshot: RegistrySnapshot(sessions: []),
            asksToConnect: [studio.id]
        )
        XCTAssertNil(reads[studio.id], "server asking to connect must not be polled silently")
        XCTAssertNotNil(reads[lab.id], "prompt-free server still polls with 0 open tabs")
        let opened = await polled.items
        XCTAssertEqual(opened, [lab.id])
        await loop.hide()
    }

    // MARK: 2. Background Keepalive lifecycle adapter, U16 mapping, Terminal FPS fanout

    func testU16BackgroundSettingsMapToKeepAlivePolicyForAllScopesAndStrategies() {
        let pinnedPause = BackgroundKeepAliveSettings(
            strategy: .pauseReading, scope: .pinned, notificationsEnabled: true, reconnectOnReturn: false
        )
        let policy1 = BackgroundKeepAlivePolicyMapping.policy(from: pinnedPause, warningLeadTime: 20)
        XCTAssertEqual(policy1.scope, .pinned)
        XCTAssertEqual(policy1.output, .pause)
        XCTAssertTrue(policy1.notificationsEnabled)
        XCTAssertEqual(policy1.warningLeadTime, 20)
        XCTAssertEqual(policy1.graceDuration, 25, "the registry's grace")
        XCTAssertEqual(policy1.warningDelay, 5)

        let allDiscard = BackgroundKeepAliveSettings(
            strategy: .readAndDiscard, scope: .all, notificationsEnabled: false, reconnectOnReturn: true
        )
        let policy2 = BackgroundKeepAlivePolicyMapping.policy(from: allDiscard)
        XCTAssertEqual(policy2.scope, .all)
        XCTAssertEqual(policy2.output, .discard)
        XCTAssertFalse(policy2.notificationsEnabled)

        let recentBuffer = BackgroundKeepAliveSettings(strategy: .readAndBuffer, scope: .mostRecent)
        let policy3 = BackgroundKeepAlivePolicyMapping.policy(from: recentBuffer)
        XCTAssertEqual(policy3.scope, .mostRecent)
        XCTAssertEqual(policy3.output, .buffer)
    }

    /// #979 PW-C2: the adapter follows the registry's single grace (the registry is the only background-task
    /// owner): the warning is scheduled from that deadline, a grace that ends cancels it, and only the return to
    /// the front clears it. `.inactive` never reaches it (M99 lives in the registry).
    func testBackgroundKeepAliveLifecycleAdapterFollowsTheRegistrysSingleGrace() async {
        let notifier = FakeKeepAliveNotifier()
        let sleeper = RecordingKeepAliveSleeper()
        let coordinator = BackgroundKeepAliveCoordinator(notifier: notifier, sleeper: sleeper)
        let adapter = BackgroundKeepAliveLifecycleAdapter(coordinator: coordinator)

        let kept = await adapter.graceBegan(
            BackgroundGrace(keptSessionIDs: ["a"], duration: .seconds(25), notificationsEnabled: true))
        XCTAssertEqual(kept, ["a"])
        await coordinator.waitForPendingWarning()
        let delays = await sleeper.requests
        let warnings = await notifier.warnings
        XCTAssertEqual(delays, [15], "M9: warn 10 s before the 25 s deadline")
        XCTAssertEqual(warnings.count, 1)

        await adapter.graceEnded()
        let clearedAtGraceEnd = await notifier.cleared
        XCTAssertEqual(clearedAtGraceEnd, 0, "the delivered warning stays until the person returns")

        await adapter.returnedToForeground()
        let clearedAfterReturn = await notifier.cleared
        XCTAssertEqual(clearedAfterReturn, 1)
        let backgrounded = await coordinator.isBackgrounded
        XCTAssertFalse(backgrounded)

        _ = await adapter.graceBegan(
            BackgroundGrace(keptSessionIDs: ["a"], duration: .seconds(25), notificationsEnabled: false))
        await coordinator.waitForPendingWarning()
        let quiet = await notifier.warnings
        XCTAssertEqual(quiet.count, 1, "notifications off: no warning")
    }

    @MainActor
    func testTerminalFrameRateFanoutAppliesSettingToOpenAndNewlyRegisteredTargets() {
        let fanout = TerminalFrameRateFanout(current: .fps60)
        let t1 = RecordingFrameRateTarget()
        fanout.register(t1)
        XCTAssertEqual(t1.applied, [.fps60])

        fanout.apply(.fps120)
        XCTAssertEqual(t1.applied, [.fps60, .fps120])

        let t2 = RecordingFrameRateTarget()
        fanout.register(t2)
        XCTAssertEqual(t2.applied, [.fps120])

        fanout.unregister(t1)
        fanout.apply(.fps30)
        XCTAssertEqual(t1.applied, [.fps60, .fps120])
        XCTAssertEqual(t2.applied, [.fps120, .fps30])

        XCTAssertNil(TerminalFrameRateFanout.range(for: .auto))
        XCTAssertEqual(TerminalFrameRateFanout.range(for: .fps30), TerminalFrameRateRangeSpec(minimum: 30, maximum: 30, preferred: 30))
        XCTAssertEqual(TerminalFrameRateFanout.range(for: .fps60), TerminalFrameRateRangeSpec(minimum: 60, maximum: 60, preferred: 60))
        XCTAssertEqual(TerminalFrameRateFanout.range(for: .fps120), TerminalFrameRateRangeSpec(minimum: 80, maximum: 120, preferred: 120))
    }

    // MARK: 3. Rex Windows vs POSIX probe & dial dispatch

    func testRexChainWiringDetectsWindowsFromNamedPipeAndEmitsPowerShellDialCommand() async throws {
        let pipe = #"\\.\pipe\rex-S-1-5-21-1-2-3-1001"#
        let endpoint = "npipe:////./pipe/rex-S-1-5-21-1-2-3-1001"
        let binary = #"C:\Users\dev\AppData\Local\Programs\rex\rex.exe"#
        let instanceId = "9ee8cfaf-871a-4c91-8dd7-90ff0b9526e6"
        let hostId = "79de2d99-d57c-40a0-b6ce-b7241c160171"
        let statusJSON = "{\"endpoint\":\"\(endpoint)\",\"instance_id\":\"\(instanceId)\",\"host_id\":\"\(hostId)\",\"api_revision\":24}"
        let connection = FastWiringFakeConnection { command in
            if command.contains("powershell.exe") {
                return (0, "\(RexProvider.binaryMarker) \(binary)\r\n\(statusJSON)\r\n")
            }
            return (1, "")
        }
        let probed = try await RexChainWiring.probe(expectedSocket: pipe, on: connection)
        XCTAssertTrue(probed.nativeWindows)
        XCTAssertEqual(probed.server.socket, pipe)
        XCTAssertEqual(probed.binary, binary)

        let dial = try RexChainWiring.dialCommand(for: probed)
        XCTAssertTrue(dial.hasPrefix("powershell.exe "), "Windows pipe must dial via PowerShell: \(dial)")
        XCTAssertFalse(connection.commands.contains { $0 == "uname -s" }, "named pipe skips extra platform probe")
    }

    func testRexChainWiringAutoDetectsWindowsHostWhenExpectedSocketIsNil() async throws {
        let pipe = #"\\.\pipe\rex-S-1-5-21-1-2-3-1002"#
        let endpoint = "npipe:////./pipe/rex-S-1-5-21-1-2-3-1002"
        let binary = #"C:\Program Files\Rex\rex.exe"#
        let instanceId = "9ee8cfaf-871a-4c91-8dd7-90ff0b9526e6"
        let hostId = "79de2d99-d57c-40a0-b6ce-b7241c160171"
        let statusJSON = "{\"endpoint\":\"\(endpoint)\",\"instance_id\":\"\(instanceId)\",\"host_id\":\"\(hostId)\",\"api_revision\":24}"
        let connection = FastWiringFakeConnection { command in
            if command == "uname -s" || command == RemoteShellCapabilities.posixProbeCommand {
                return (1, "")
            }
            if command == RemoteShellCapabilities.windowsProbeCommand {
                return (0, "\(RemoteShellCapabilities.windowsMarker)\r\n")
            }
            if command.contains("powershell.exe") {
                return (0, "\(RexProvider.binaryMarker) \(binary)\r\n\(statusJSON)\r\n")
            }
            return (1, "")
        }
        let probed = try await RexChainWiring.probe(expectedSocket: nil, on: connection)
        XCTAssertTrue(probed.nativeWindows)
        XCTAssertEqual(probed.server.socket, pipe)
        let dial = try RexChainWiring.dialCommand(for: probed)
        XCTAssertTrue(dial.hasPrefix("powershell.exe "))
    }

    func testRexChainWiringUsesPosixProbeAndPosixDialCommandOnLinuxOrMac() async throws {
        let socket = "/tmp/rex-1000.sock"
        let instanceId = "9ee8cfaf-871a-4c91-8dd7-90ff0b9526e6"
        let hostId = "79de2d99-d57c-40a0-b6ce-b7241c160171"
        let statusJSON = "{\"endpoint\":\"unix://\(socket)\",\"instance_id\":\"\(instanceId)\",\"host_id\":\"\(hostId)\",\"api_revision\":24}"
        let connection = FastWiringFakeConnection { command in
            if command == "uname -s" { return (0, "Darwin\n") }
            if command == RemoteShellCapabilities.posixProbeCommand { return (0, "\(RemoteShellCapabilities.posixMarker)\n") }
            if command.contains("rex_bin=") {
                return (0, "\(statusJSON)\n")
            }
            return (1, "")
        }
        let probed = try await RexChainWiring.probe(expectedSocket: nil, on: connection)
        XCTAssertFalse(probed.nativeWindows)
        XCTAssertEqual(probed.server.socket, socket)
        let dial = try RexChainWiring.dialCommand(for: probed)
        XCTAssertTrue(dial.contains("dial-stdio"))
        XCTAssertTrue(dial.contains("unix://"))
        XCTAssertFalse(dial.contains("powershell.exe"))
    }

    // MARK: 4. Delete-computer revocation & notificationsConfigured wiring

    func testDeleteComputerNotificationsConfiguredReadsRealDeviceAndHostStore() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt

        let unconfigured = await DeleteComputerWiring.notificationsConfigured(
            hostId: "s1", deviceConfigured: false, defaults: defaults
        )
        XCTAssertFalse(unconfigured)

        let deviceOnly = await DeleteComputerWiring.notificationsConfigured(
            hostId: "s1", deviceConfigured: true, defaults: defaults
        )
        XCTAssertFalse(deviceOnly)

        try await defaults.write(
            .object(["binary": .string("abc123")]),
            to: DefaultsKeys.notificationDaemon.key("s1"),
            receipt: receipt
        )
        let configuredDaemon = await DeleteComputerWiring.notificationsConfigured(
            hostId: "s1", deviceConfigured: true, defaults: defaults
        )
        XCTAssertTrue(configuredDaemon)

        let disabledDeviceWithDaemon = await DeleteComputerWiring.notificationsConfigured(
            hostId: "s1", deviceConfigured: false, defaults: defaults
        )
        XCTAssertFalse(disabledDeviceWithDaemon)

        try await defaults.write(
            "pub-key-1",
            to: DefaultsKeys.notificationE2E.key("s2"),
            receipt: receipt
        )
        let configuredE2E = await DeleteComputerWiring.notificationsConfigured(
            hostId: "s2", deviceConfigured: true, defaults: defaults
        )
        XCTAssertTrue(configuredE2E)
    }

    func testDeleteComputerRevocationAdapterHandlesRevokedNothingToRevokeCancelledAndUnreachable() async {
        let validDeviceKeyID = "se-p256:11111111-2222-3333-4444-555555555555"
        var withKeyDraft = studio
        withKeyDraft.authMethod = .sshKey
        withKeyDraft.identityKeyId = validDeviceKeyID
        let withKey = withKeyDraft
        let labServer = lab
        let revoker = RecordingRevoker()
        let failures = Recorder<String>()
        let adapter = DeleteComputerRevocationAdapter(
            servers: { [withKey, labServer] },
            revoker: revoker,
            onRevokeFailure: { err in Task { await failures.add(err.message) } }
        )

        let hasKey = await adapter.hasDeviceKey(serverID: withKey.id)
        let noKey = await adapter.hasDeviceKey(serverID: lab.id)
        XCTAssertEqual(hasKey, .yes)
        XCTAssertEqual(noKey, .no)

        let nothing = await adapter.revoke(serverID: lab.id)
        XCTAssertEqual(nothing, .nothingToRevoke)

        let revoked = await adapter.revoke(serverID: withKey.id)
        XCTAssertEqual(revoked, .revoked)
        XCTAssertEqual(revoker.requests, [DeviceKeyRevokeRequest(hostId: withKey.id, keyId: validDeviceKeyID)])

        revoker.outcome = .failure(DeviceKeySeamError.failed("Removal cancelled. The key stays on this device and on the computer."))
        let cancelled = await adapter.revoke(serverID: withKey.id)
        XCTAssertEqual(cancelled, .cancelled)

        revoker.outcome = .failure(DeviceKeySeamError.failed("The connection dropped."))
        let unreachable = await adapter.revoke(serverID: withKey.id)
        XCTAssertEqual(unreachable, .unreachable)
    }

    // MARK: 5. Hook host entry, Files creation backend, Terminal image-path & Connection details

    @MainActor
    func testHookHostWiringBuildsModelAndTargetBoundSecuritySummaryWithoutBiometrics() async {
        let ops = FakeHookStatusOps()
        let model = HookHostWiring.makeModel(hostId: studio.id, operations: ops)
        await model.retry()
        XCTAssertEqual(model.status.state, .updateAvailable)
        let checks = await ops.checkCount
        XCTAssertEqual(checks, 1)

        model.requestInstall()
        await model.confirmInstall()
        XCTAssertEqual(model.status.state, .ready)
        let installs = await ops.installCount
        XCTAssertEqual(installs, 1)

        var withKey = studio
        withKey.identityKeyId = "se-p256:aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee"
        let summary = HookHostWiring.makeSecuritySummary(server: withKey, supported: true, phaseRevoked: false)
        XCTAssertEqual(summary.summary?.status, "Ready")
    }

    func testFilesBrowserBackendSupportsLiveCreateFileAndCreateDirectory() async throws {
        let remote = FakeCreationRemoteBackend()
        let browser = ShinFilesBrowserBackend(
            backend: remote,
            rename: { _, _ in },
            delete: { _ in }
        )
        let file = try await browser.createFile(named: "notes.md", inDirectory: "/srv/app")
        XCTAssertEqual(file.path, "/srv/app/notes.md")
        XCTAssertEqual(file.kind, .file)
        let dir = try await browser.createDirectory(named: "docs", inDirectory: "/srv/app")
        XCTAssertEqual(dir.path, "/srv/app/docs")
        XCTAssertEqual(dir.kind, .directory)
        XCTAssertEqual(remote.createdFiles, ["/srv/app/notes.md"])
        XCTAssertEqual(remote.createdDirs, ["/srv/app/docs"])

        let sftpWrapped = SFTPFileBackend(
            backend: remote,
            read: { _, _ in Data() },
            write: { _, _ in },
            create: { _ in },
            rename: { _, _ in },
            delete: { _ in },
            createFileEntry: { name, directory in try await browser.createFile(named: name, inDirectory: directory) },
            createDirectoryEntry: { name, directory in try await browser.createDirectory(named: name, inDirectory: directory) }
        )
        let createdViaWrapper = try await sftpWrapped.createFile(named: "index.txt", inDirectory: "/srv/app")
        XCTAssertEqual(createdViaWrapper.path, "/srv/app/index.txt")
    }

    func testTerminalImageThumbnailLoaderDeduplicatesCachesAndEnforcesByteLimit() async {
        let entry = TerminalImagePathWiring.remoteEntry(forPath: "/Users/dev/shots/preview.png")
        XCTAssertEqual(entry.name, "preview.png")
        XCTAssertEqual(entry.path, "/Users/dev/shots/preview.png")
        XCTAssertEqual(TerminalImagePathWiring.parentDirectory(ofPath: "/Users/dev/shots/preview.png"), "/Users/dev/shots")

        let reads = Recorder<String>()
        let loader = TerminalImageThumbnailLoader(maxBytes: 1024, maxEntries: 4) { serverID, path, limit in
            await reads.add("\(serverID):\(path):\(limit)")
            if path.hasSuffix("huge.png") { return Data(repeating: 0xAB, count: 2048) }
            return Data([0x89, 0x50, 0x4E, 0x47])
        }
        let first = await loader.load(serverID: "s1", path: "/tmp/a.png")
        let cached = await loader.load(serverID: "s1", path: "/tmp/a.png")
        XCTAssertEqual(first, Data([0x89, 0x50, 0x4E, 0x47]))
        XCTAssertEqual(cached, first)
        let huge = await loader.load(serverID: "s1", path: "/tmp/huge.png")
        XCTAssertNil(huge, "oversized thumbnail payload must be rejected")
        let callLog = await reads.items
        XCTAssertEqual(callLog, ["s1:/tmp/a.png:1024", "s1:/tmp/huge.png:1024"])
    }

    func testConnectionDetailsSummaryIncludesHostPortAuthJumpChainAndTransport() {
        var jumpServer = lab
        jumpServer.authMethod = .sshKey
        jumpServer.identityKeyId = "se-p256:99999999-8888-7777-6666-555555555555"
        jumpServer.jumpChain = [
            SshJumpHost(id: "j1", host: "bastion.example", port: 2200, username: "jump", authMethod: .sshKey)
        ]
        let session = OpenSession(
            id: "tab-1", serverID: jumpServer.id, title: "Agent",
            target: RemoteSessionTarget(manager: .hc, name: "t1"), status: .connected
        )
        let summary = ConnectionDetailsSummary.build(server: jumpServer, session: session)
        XCTAssertEqual(summary.title, "Lab")
        let map = Dictionary(uniqueKeysWithValues: summary.rows.map { ($0.title, $0.value) })
        XCTAssertEqual(map["Host"], "192.0.2.5")
        XCTAssertEqual(map["Port"], "2222")
        XCTAssertEqual(map["User"], "ops")
        XCTAssertTrue(map["Authentication"]?.contains("Device Key") == true)
        XCTAssertEqual(map["Jump Chain"], "jump@bastion.example:2200")
        XCTAssertTrue(map["Transport"]?.contains("SSH") == true)
        XCTAssertTrue(map["Transport"]?.contains("hc") == true || map["Transport"]?.contains("herdr") == true)
    }
}
