import AppCore
import AppWiring
import Foundation
import ScreenUI
import ShinConnect
import ShinKit
import ShinKitTesting
import ShinModels
import ShinRouting
import ShinStore
import ShinphonyRemoteScreen
import XCTest

final class RemoteScreenWiringTests: XCTestCase {
    func testWindowsHookCommandEmbedsRegistryBinaryHashAndPowerShellEncodedCommand() throws {
        let hash = String(repeating: "a", count: 64)
        let command = ChainScreenHostRemoteTransport.hookCommand(args: ["screen", "status", "--json"], windows: true, registryBinary: hash)
        let encoded = try XCTUnwrap(command.split(separator: " ").last)
        let decoded = try XCTUnwrap(Data(base64Encoded: String(encoded)).flatMap { String(data: $0, encoding: .utf16LittleEndian) })
        XCTAssertTrue(decoded.contains("shinphony-hook-\(hash).exe"))
        XCTAssertTrue(decoded.contains("screen status --json"))
    }

    func testWindowsHookDiscoveryUsesDotNetAndToleratesNativeStderr() throws {
        for hash in [nil, String(repeating: "a", count: 64)] {
            let command = ChainScreenHostRemoteTransport.hookCommand(
                args: ["screen", "status", "--json"], windows: true, registryBinary: hash
            )
            let encoded = try XCTUnwrap(command.split(separator: " ").last)
            let script = try XCTUnwrap(Data(base64Encoded: String(encoded)).flatMap {
                String(data: $0, encoding: .utf16LittleEndian)
            })
            let banned = ["Join-Path", "Test-Path", "Get-Content", "ConvertFrom-Json", "Split-Path",
                          "Get-ChildItem", "Where-Object", "Sort-Object", "Select-Object"]
            XCTAssertEqual(banned.filter { script.localizedCaseInsensitiveContains($0) }, [])
            for required in ["[Environment]::GetFolderPath('UserProfile')", "[IO.Path]::Combine",
                             "[IO.File]::ReadAllText", "[regex]::Match", "[regex]::Unescape",
                             "[IO.Path]::IsPathRooted($p)", "[IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($p))",
                             "[IO.File]::Exists($p)", "[IO.Directory]::Exists", "EnumerateFiles('*.exe')",
                             "LastWriteTimeUtc", #"[Console]::WriteLine('{"hook":"none"}')"#,
                             "$ErrorActionPreference='Continue'; & $b screen status --json; exit $LASTEXITCODE"] {
                XCTAssertTrue(script.contains(required), required)
            }
        }
    }

    func testWindowsHookDiscoveryExportsFallbackHomeAndStopsWhenMissing() throws {
        let command = ChainScreenHostRemoteTransport.hookCommand(
            args: ["screen", "status", "--json"], windows: true, registryBinary: nil
        )
        let encoded = try XCTUnwrap(command.split(separator: " ").last)
        let script = try XCTUnwrap(Data(base64Encoded: String(encoded)).flatMap {
            String(data: $0, encoding: .utf16LittleEndian)
        })
        let fallback = try XCTUnwrap(script.range(of: "[Environment]::GetFolderPath('UserProfile')"))
        let discovery = try XCTUnwrap(script.range(of: "[IO.Path]::Combine($u, '.shinphony-agent')"))
        let homePrelude = script[fallback.upperBound..<discovery.lowerBound]
        XCTAssertTrue(homePrelude.contains("$env:USERPROFILE = $u"))
        XCTAssertTrue(homePrelude.contains(#"if ([string]::IsNullOrEmpty($u)) { [Console]::WriteLine('{"hook":"none"}'); exit 0 }"#))
    }

    func testHookStderrRecognizesOnlyFixedStateDirectoryTokensWithoutJSON() async throws {
        let validJSON = #"{"installed":true}"#
        let stateDirJSON = #"{"error":"state-dir"}"#
        let cases: [(String, String, String)] = [
            ("", "unsafe_state_directory", stateDirJSON),
            ("", "warning\r\n  unsafe_state_directory_owner  \r\n", stateDirJSON),
            ("", "unsafe_state_directory_acl", stateDirJSON),
            ("", "state-dir", stateDirJSON),
            ("", "usage: hook app", ""),
            ("", "unknown_command", ""),
            ("", "generic shell error", ""),
            ("", "unsafe_state_directory_owner: details", ""),
            ("", "unsafe_state_directory_abcdefghijklmnopq", ""),
            (validJSON, "unsafe_state_directory", validJSON),
            (#"{"hook":"none"}"#, "unsafe_state_directory", #"{"hook":"none"}"#),
            ("usage: hook app", "unknown_command", "usage: hook app")
        ]
        for (stdout, stderr, expected) in cases {
            let connection = ScreenFakeChainConnection(execHandler: { _ in (stdout, 1) }, stderr: stderr)
            let remote = ChainScreenHostRemoteTransport(connection: connection, isWindows: true)
            let output = try await remote.runHookCommand(["app", "status", "--json"], stdin: nil)
            XCTAssertEqual(output, expected, "stderr fixture: \(stderr)")
            XCTAssertEqual(connection.lastExecChannel?.closedCount, 1)
        }
    }

    func testAppScreenSetupAndInstallShareCachedPlatformRecovery() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AppScreen.swift")
        let source = try String(contentsOf: app, encoding: .utf8)
        let setupStart = try XCTUnwrap(source.range(of: "private func runScreenSetupAction("))
        let installStart = try XCTUnwrap(source.range(of: "private func installOrUpdateScreenHost("))
        let setup = source[setupStart.lowerBound..<installStart.lowerBound]
        let install = source[installStart.lowerBound...]
        let cacheRead = "ServerPlatformStore.read(serverID: server.id, defaults: services.defaults)"
        XCTAssertTrue(setup.contains(cacheRead))
        XCTAssertTrue(install.contains(cacheRead))
        XCTAssertTrue(setup.contains("screenStatusCommand(command,"))
        XCTAssertTrue(install.contains("screenStatusCommand("))
        let hookInstall = try XCTUnwrap(setup.range(of: "installHookStatus("))
        let setupCacheRead = try XCTUnwrap(setup.range(of: cacheRead))
        XCTAssertLessThan(hookInstall.upperBound, setupCacheRead.lowerBound)

        let presentStart = try XCTUnwrap(source.range(of: "func presentScreenHostStatus("))
        let presentEnd = try XCTUnwrap(source.range(of: "func makeScreenOnboarding("))
        let present = source[presentStart.lowerBound..<presentEnd.lowerBound]
        XCTAssertTrue(present.contains("@MainActor func syncPlatform("))
        XCTAssertTrue(present.contains(cacheRead))
        let constructed = try XCTUnwrap(present.range(of: "statusVC = vc"))
        let handlers = [("onRefreshStatus", "try await refresh()"),
                        ("onInstallOrUpdate", "try await installOrUpdate(isUpdate)"),
                        ("onSetupAction", "try await self.runScreenSetupAction(")]
        for (handler, call) in handlers {
            guard let start = present.range(of: "statusVC.\(handler) = {") else {
                XCTFail("Missing wrapped \(handler)")
                continue
            }
            XCTAssertGreaterThan(start.lowerBound, constructed.upperBound)
            let suffix = present[start.upperBound...]
            let end = try XCTUnwrap(suffix.range(of: "\n            }"))
            let body = suffix[..<end.lowerBound]
            XCTAssertTrue(body.contains(call), handler)
            XCTAssertEqual(body.components(separatedBy: "await syncPlatform(statusVC)").count - 1, 2, handler)
            XCTAssertNotNil(body.range(
                of: #"await syncPlatform\(statusVC\)\s+return \w+\s*\}\s*catch\s*\{\s*await syncPlatform\(statusVC\)\s+throw error"#,
                options: .regularExpression
            ), handler)
        }
    }

    func testServerPlatformStoreRoundTripsThroughM5RootHistoryForWindowsLinuxDarwin() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        for (raw, canonical) in [("msys", "Windows"), ("linux", "Linux"), ("macos", "Darwin")] {
            await ServerPlatformStore.record(serverID: "s", platform: raw, defaults: defaults, receipt: receipt)
            let actual = await M5RootHistory.serverPlatform(serverID: "s", defaults: defaults)
            XCTAssertEqual(actual, canonical)
        }
    }


    func testChainScreenHostRemoteTransportFeedsArmTokenOverStdinNeverCommandLine() async throws {
        let token = String(repeating: "12", count: 32)
        let nonce = "abcdef0123456789"
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: token, nonce: nonce))

        let connection = ScreenFakeChainConnection { command in
            XCTAssertFalse(command.contains(token), "Handoff token must never appear in SSH exec command line")
            XCTAssertFalse(command.contains(nonce), "Handoff nonce must never appear in SSH exec command line")
            XCTAssertTrue(command.contains("screen arm --json"), command)
            return (#"{"ok":true}"# + "\n", 0)
        }
        let remote = ChainScreenHostRemoteTransport(connection: connection, isWindows: false)
        let output = try await remote.runHookCommand(["screen", "arm", "--json"], stdin: ticket.armStdinJSON())

        XCTAssertTrue(output.contains(#""ok":true"#))
        let execChannel = try XCTUnwrap(connection.lastExecChannel)
        let stdinText = String(decoding: execChannel.written.reduce(Data(), +), as: UTF8.self)
        XCTAssertEqual(stdinText, ticket.armStdinJSON())
        XCTAssertTrue(execChannel.didCloseInput)
    }

    @MainActor
    func testScreenSessionLifecycleOpenPauseResumeAndClose() async throws {
        let token = String(repeating: "34", count: 32)
        let nonce = "0123456789abcdef"
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: token, nonce: nonce))
        let tcpChannel = ScreenFakeByteChannel(autoWelcomeOnHello: true)
        let connection = ScreenFakeChainConnection(
            execHandler: { command in
                if command.contains("screen status --json") {
                    return (#"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"active","ports":[47312]}"#, 0)
                }
                if command.contains("screen arm --json") {
                    return (#"{"ok":true}"#, 0)
                }
                return ("", 0)
            },
            tcpHandler: { host, port in
                XCTAssertEqual(host, "127.0.0.1")
                XCTAssertEqual(port, 47312)
                return tcpChannel
            }
        )

        let server = ServerProfile(id: "mac-1", name: "Mac Studio", host: "mac.local", port: 22, username: "me")
        let manager = ScreenSessionLifecycleManager(
            entitlementAllowed: { true },
            dial: { _, suppliedTicket, maxWidth, maxHeight in
                let remote = ChainScreenHostRemoteTransport(connection: connection, isWindows: false)
                let handoff = ScreenHostHandoffController(platform: .macOS, candidatePorts: [47312])
                let result = try await handoff.handoffAndDial(
                    using: remote,
                    ticket: suppliedTicket ?? .generate(),
                    maxWidth: maxWidth,
                    maxHeight: maxHeight
                )
                return result.endpoint
            },
            networkMonitor: { ScreenFixedNetworkMonitor() }
        )

        let controller = try XCTUnwrap(manager.open(server: server, ticket: ticket))
        XCTAssertEqual(manager.activeServerID, "mac-1")

        try await waitUntil { controller.state == .connected }
        XCTAssertEqual(controller.frameSize, CGSize(width: 1280, height: 800))

        manager.applyLifecyclePhase(.background, isVisible: true)
        XCTAssertEqual(controller.state, .paused)

        manager.applyLifecyclePhase(.active, isVisible: true)
        XCTAssertEqual(controller.state, .connected)

        manager.closeActive()
        XCTAssertEqual(controller.state, .closed)
        XCTAssertNil(manager.activeController)
        XCTAssertNil(manager.activeServerID)
        try await waitUntil { tcpChannel.closedCount >= 1 }
    }

    @MainActor
    func testScreenSessionLifecycleBlockedWithoutEntitlementAndCleansUpOnFailure() async throws {
        let server = ServerProfile(id: "mac-2", name: "MacBook", host: "mbp.local", port: 22, username: "me")
        let blockedManager = ScreenSessionLifecycleManager(
            entitlementAllowed: { false },
            dial: { _, _, _, _ in throw ScreenHostHandoffError("should not dial") },
            networkMonitor: { ScreenFixedNetworkMonitor() }
        )
        XCTAssertNil(blockedManager.open(server: server))
        XCTAssertNil(blockedManager.activeController)

        let failingManager = ScreenSessionLifecycleManager(
            entitlementAllowed: { true },
            dial: { _, _, _, _ in throw ScreenHostHandoffError("Install the Hook App on this computer to use Remote screen.") },
            networkMonitor: { ScreenFixedNetworkMonitor() }
        )
        let controller = try XCTUnwrap(failingManager.open(server: server))
        try await waitUntil {
            if case .failed = controller.state { return true }
            return false
        }
        if case let .failed(failure) = controller.state {
            XCTAssertTrue(failure.message.contains("Install the Hook App"))
        } else {
            XCTFail("Expected failed state")
        }
        failingManager.closeActive()
        XCTAssertEqual(controller.state, .closed)
        XCTAssertNil(failingManager.activeController)
    }

    /// `#855` Round 2 P0-1: concurrent `send()` calls must never spawn two overlapping drain loops, must keep
    /// each sender's chunk order, and must deliver every byte exactly once.
    @MainActor
    func testByteChannelScreenTransportConcurrentSendPreservesOrderWithoutDoubleDrain() async throws {
        let channel = ConcurrencyProbeChannel()
        let transport = ByteChannelScreenTransport(channel: channel)
        let senders = 64
        let perSender = 8
        let chunkSize = 8

        DispatchQueue.concurrentPerform(iterations: senders) { sender in
            for seq in 0..<perSender {
                var chunk = Data([UInt8(sender & 0xFF), UInt8(seq)])
                chunk.append(Data(repeating: UInt8(sender & 0xFF), count: chunkSize - 2))
                transport.send(chunk)
            }
        }

        let expectedBytes = senders * perSender * chunkSize
        try await waitUntil { channel.writtenByteCount >= expectedBytes }

        let joined = channel.written.reduce(Data(), +)
        var perSenderLast = [Int](repeating: -1, count: 256)
        var orderOK = true
        for offset in stride(from: 0, to: joined.count - chunkSize + 1, by: chunkSize) {
            let sender = Int(joined[offset])
            let seq = Int(joined[offset + 1])
            if seq <= perSenderLast[sender] { orderOK = false }
            perSenderLast[sender] = seq
        }

        print("SCREENUI_CONCURRENT writes=\(channel.written.count) overlap=\(channel.overlapDetected) "
            + "bytes=\(channel.writtenByteCount) orderOK=\(orderOK)")
        XCTAssertFalse(channel.overlapDetected, "two drain loops must never call channel.write concurrently")
        XCTAssertEqual(channel.writtenByteCount, expectedBytes, "every sent byte must be written once")
        XCTAssertTrue(orderOK, "each sender's chunks must keep their order on the wire")
    }

    /// (g) `#855` P1-2: rapid outbound bursts must coalesce into few `channel.write` calls, order preserved.
    @MainActor
    func testByteChannelScreenTransportBatchesBurstWrites() async throws {
        let channel = BatchingByteChannel()
        let transport = ByteChannelScreenTransport(channel: channel)

        var expected = Data()
        for i in 0..<100 {
            var chunk = Data()
            chunk.append(UInt8(i % 251))
            chunk.append(contentsOf: [UInt8(i & 0xFF), UInt8((i >> 8) & 0xFF), UInt8(i % 7)])
            expected.append(chunk)
            transport.send(chunk)
        }
        // Hold the channel's first write so the whole burst accumulates; a batching transport must then drain the
        // remaining 99 chunks in one write, deterministically.
        channel.openGate()

        try await waitUntil { channel.writtenByteCount == expected.count }
        let writes = channel.written
        let joined = writes.reduce(Data(), +)
        print("SCREENUI_BATCH writes=\(writes.count) sends=100")
        XCTAssertLessThanOrEqual(writes.count, 3, "a 100-chunk burst must coalesce into few writes (was \(writes.count))")
        XCTAssertEqual(joined, expected, "byte-for-byte order must be preserved")
    }

    /// L1-A (iter-20261221-131): a write that fails on a half-open channel closes the transport and tells the
    /// session, instead of silently dropping the bytes and leaving the read side hanging.
    @MainActor
    func testByteChannelTransportPropagatesHalfOpenWriteErrorToOnClose() async throws {
        let channel = FailingWriteByteChannel()
        let transport = ByteChannelScreenTransport(channel: channel)
        let closes = CloseRecorder()
        transport.start(onReceive: { _ in }, onClose: { closes.record($0) })
        transport.send(Data([0x09, 0, 0, 0, 0]))

        try await waitUntil { closes.count >= 1 }
        try await Task.sleep(nanoseconds: 30_000_000)
        print("SCREEN_WRITE_ERROR onClose=\(closes.count) reason=\(closes.reasons.first.flatMap { $0 } ?? "nil") "
            + "readCancelled=\(channel.readCancelled) channelClosed=\(channel.closeCount)")
        XCTAssertEqual(closes.count, 1, "onClose fires exactly once")
        let reason = try XCTUnwrap(closes.reasons.first ?? nil, "onClose carries the write error")
        XCTAssertTrue(reason.contains("broken pipe"), reason)
        try await waitUntil { channel.readCancelled }
        XCTAssertTrue(channel.readCancelled, "the read task is cancelled")
        XCTAssertGreaterThanOrEqual(channel.closeCount, 1, "the channel is torn down")

        transport.send(Data([0x09, 0, 0, 0, 0]))
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(channel.writeAttempts, 1, "nothing is written after the failure")
        transport.close()
        XCTAssertEqual(closes.count, 1, "a later close() does not report twice")
    }

    /// L1-B (iter-20261221-131): U24 control settings persist per computer across open and close.
    @MainActor
    func testPerServerControlSettingsU24PersistsAcrossOpenAndClose() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let serverA = ServerProfile(id: "mac-a", name: "Mac A", host: "a.local", port: 22, username: "me")
        let serverB = ServerProfile(id: "mac-b", name: "Mac B", host: "b.local", port: 22, username: "me")

        func makeManager() -> ScreenSessionLifecycleManager {
            ScreenSessionLifecycleManager(
                entitlementAllowed: { true },
                dial: { _, _, _, _ in throw ScreenHostHandoffError("offline in this test") },
                networkMonitor: { ScreenFixedNetworkMonitor() },
                controlSettings: RemoteScreenControlSettingsStore(defaults: defaults, receipt: receipt)
            )
        }

        let manager = makeManager()
        let firstOpened = await manager.openRestoringControls(server: serverA)
        let first = try XCTUnwrap(firstOpened)
        XCTAssertEqual(manager.activeControlSettings, ScreenControlSettings(), "a new computer starts at defaults")
        XCTAssertEqual(first.qualityChoice, .auto)

        var changed = manager.activeControlSettings
        changed.inputMode = .directTouch
        changed.qualityChoice = .balanced
        changed.pointerSize = .large
        await manager.updateActiveControlSettings(changed)
        XCTAssertEqual(first.qualityChoice, .balanced, "a quality change applies to the open session")
        manager.closeActive()

        let stored = await defaults.read(DefaultsKeys.remoteScreenControls.key("mac-a")).value
        print("SCREEN_U24 stored=\(stored ?? "nil")")
        XCTAssertEqual(stored.flatMap(ScreenControlSettings.decode), changed)

        // Reopen A (a fresh manager and store, as after an app relaunch) and open B.
        let relaunched = makeManager()
        let reopenedOpened = await relaunched.openRestoringControls(server: serverA)
        let reopened = try XCTUnwrap(reopenedOpened)
        let restored = relaunched.activeControlSettings
        XCTAssertEqual(restored.inputMode, .directTouch)
        XCTAssertEqual(restored.qualityChoice, .balanced)
        XCTAssertEqual(restored.pointerSize, .large)
        XCTAssertEqual(reopened.qualityChoice, .balanced, "the stored quality reaches the session")
        relaunched.closeActive()

        let otherOpened = await relaunched.openRestoringControls(server: serverB)
        let other = try XCTUnwrap(otherOpened)
        XCTAssertEqual(relaunched.activeControlSettings, ScreenControlSettings(), "server B keeps its defaults")
        XCTAssertEqual(other.qualityChoice, .auto)
        relaunched.closeActive()
    }

    // MARK: - L1-E (iter-20261221-131, PR-A3): Pro gate on every entry point, U24 restored on open

    @MainActor
    func testOpenRemoteScreenAllowsAllUsersWithoutUpsell() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let store = RemoteScreenControlSettingsStore(defaults: defaults, receipt: receipt)
        let saved = ScreenControlSettings(inputMode: .directTouch, preset: .best, resolution: .p1080, maxMbps: 6, pointerSize: .large)
        await store.save(saved, forServer: "linux-1")
        let server = ServerProfile(id: "linux-1", name: "Kubuntu", host: "kubuntu.local", port: 22, username: "me")

        for entry in RemoteScreenEntryPoint.allCases {
            let dials = RemoteScreenDialCounter()
            let manager = ScreenSessionLifecycleManager(
                entitlementAllowed: { true },
                dial: { _, _, _, _ in
                    dials.increment()
                    throw ScreenHostHandoffError("offline in this test")
                },
                networkMonitor: { ScreenFixedNetworkMonitor() },
                controlSettings: store
            )

            let controller = await manager.openRestoringControls(server: server, hostPlatform: "Linux")
            XCTAssertNotNil(controller, "via \(entry)")
            XCTAssertEqual(manager.activeControlSettings, saved, "U24 settings restored on open")
            try await waitUntil { dials.count >= 1 }
            XCTAssertGreaterThanOrEqual(dials.count, 1, "via \(entry) dials")
            manager.closeActive()
        }
    }

    /// D6: the legacy `shinphony://screen-host/start` handoff link is retired; it lands on Home as unsupported.
    @MainActor
    func testRetiredScreenHostStartURLLandsOnHomeAsUnsupported() throws {
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: String(repeating: "ef", count: 32), nonce: "fedcba9876543210"))
        let url = try XCTUnwrap(URL(string: "shinphony://screen-host/start?v=1&token=\(ticket.token)&nonce=\(ticket.nonce)"))
        var unsupported = 0
        let handler = AppLinkHandler(
            presentPairing: { _ in XCTFail("unexpected pairing") },
            openActivity: { _ in XCTFail("unexpected activity") },
            showUnsupported: { unsupported += 1 }
        )
        XCTAssertFalse(handler.open(url))
        XCTAssertEqual(unsupported, 1)
    }

    @MainActor
    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() {
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(condition())
    }
}

private final class CloseRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var _reasons: [String?] = []
    var reasons: [String?] { lock.withLock { _reasons } }
    var count: Int { lock.withLock { _reasons.count } }
    func record(_ reason: String?) { lock.withLock { _reasons.append(reason) } }
}

/// A half-open channel: every `write` throws, and the read stream never ends unless its reader is cancelled.
private final class FailingWriteByteChannel: ByteChannel, @unchecked Sendable {
    struct BrokenPipe: Error, CustomStringConvertible {
        var description: String { "broken pipe" }
    }

    private let lock = NSLock()
    private var _writeAttempts = 0
    private var _closeCount = 0
    private var _readCancelled = false

    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation

    init() {
        let (out, outCont) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        output = out
        outputContinuation = outCont
        (errors, _) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        let flag = ReadCancelFlag()
        self.flag = flag
        outCont.onTermination = { termination in
            if case .cancelled = termination { flag.set() }
        }
    }

    private let flag: ReadCancelFlag
    var writeAttempts: Int { lock.withLock { _writeAttempts } }
    var closeCount: Int { lock.withLock { _closeCount } }
    var readCancelled: Bool { flag.isSet }

    func write(_ data: Data) async throws {
        lock.withLock { _writeAttempts += 1 }
        throw BrokenPipe()
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? { nil }
    func close() async { lock.withLock { _closeCount += 1 } }
}

private final class ReadCancelFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

private final class ScreenFixedNetworkMonitor: ScreenNetworkMonitoring, @unchecked Sendable {
    var currentPath: ScreenNetworkPath { ScreenNetworkPath() }
    func start(onChange: @escaping @Sendable (ScreenNetworkPath) -> Void) {}
    func stop() {}
}

/// A `ByteChannel` that flags concurrent `write` calls and keeps what was written, for the Round 2 drain-race test.
private final class ConcurrencyProbeChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _written: [Data] = []
    private var _writtenByteCount = 0
    private var activeWrites = 0
    private var _overlapDetected = false

    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let errorsContinuation: AsyncThrowingStream<Data, any Error>.Continuation

    init() {
        (output, outputContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        (errors, errorsContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
    }

    var written: [Data] { lock.withLock { _written } }
    var writtenByteCount: Int { lock.withLock { _writtenByteCount } }
    var overlapDetected: Bool { lock.withLock { _overlapDetected } }

    func write(_ data: Data) async throws {
        lock.withLock {
            if activeWrites > 0 { _overlapDetected = true }
            activeWrites += 1
            _written.append(data)
            _writtenByteCount += data.count
        }
        await Task.yield()
        await Task.yield()
        lock.withLock { activeWrites -= 1 }
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? { 0 }
    func close() async {}
}

/// A `ByteChannel` whose first `write` is held until `openGate()`, so a burst can accumulate deterministically.
private final class BatchingByteChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var _written: [Data] = []
    private var _writtenByteCount = 0
    private var gateOpen = false
    private var gateWaiters: [CheckedContinuation<Void, Never>] = []

    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let outputContinuation: AsyncThrowingStream<Data, any Error>.Continuation
    private let errorsContinuation: AsyncThrowingStream<Data, any Error>.Continuation

    init() {
        (output, outputContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
        (errors, errorsContinuation) = AsyncThrowingStream.makeStream(of: Data.self, throwing: (any Error).self)
    }

    var written: [Data] { lock.withLock { _written } }
    var writtenByteCount: Int { lock.withLock { _writtenByteCount } }

    func openGate() {
        let waiters: [CheckedContinuation<Void, Never>] = lock.withLock {
            gateOpen = true
            let w = gateWaiters
            gateWaiters.removeAll()
            return w
        }
        waiters.forEach { $0.resume() }
    }

    func write(_ data: Data) async throws {
        lock.withLock {
            _written.append(data)
            _writtenByteCount += data.count
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            let alreadyOpen: Bool = lock.withLock {
                if gateOpen { return true }
                gateWaiters.append(continuation)
                return false
            }
            if alreadyOpen { continuation.resume() }
        }
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async {}
    func exitStatus() async -> Int32? { 0 }
    func close() async {}
}

private final class ScreenFakeByteChannel: ByteChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var outputCont: AsyncThrowingStream<Data, any Error>.Continuation!
    private var errorsCont: AsyncThrowingStream<Data, any Error>.Continuation!
    let output: AsyncThrowingStream<Data, any Error>
    let errors: AsyncThrowingStream<Data, any Error>
    private let autoWelcomeOnHello: Bool
    private var _written: [Data] = []
    private var _didCloseInput = false
    private var _closedCount = 0
    private var _sentWelcome = false
    var exitCode: Int32 = 0

    init(stdout: String? = nil, stderr: String = "", exitCode: Int32 = 0, autoWelcomeOnHello: Bool = false) {
        self.exitCode = exitCode
        self.autoWelcomeOnHello = autoWelcomeOnHello
        var out: AsyncThrowingStream<Data, any Error>.Continuation!
        var err: AsyncThrowingStream<Data, any Error>.Continuation!
        output = AsyncThrowingStream { out = $0 }
        errors = AsyncThrowingStream { err = $0 }
        outputCont = out
        errorsCont = err
        if let stdout {
            if !stdout.isEmpty { out.yield(Data(stdout.utf8)) }
            out.finish()
            if !stderr.isEmpty { err.yield(Data(stderr.utf8)) }
            err.finish()
        }
    }

    var written: [Data] { lock.withLock { _written } }
    var didCloseInput: Bool { lock.withLock { _didCloseInput } }
    var closedCount: Int { lock.withLock { _closedCount } }

    func write(_ data: Data) async throws {
        let shouldReply: Bool = lock.withLock {
            _written.append(data)
            if autoWelcomeOnHello && !_sentWelcome && !data.isEmpty {
                _sentWelcome = true
                return true
            }
            return false
        }
        if shouldReply {
            let welcome = ScreenHostMessage.welcome(version: ScreenHostMessage.version, width: 1280, height: 800, codec: .h264).encoded()
            outputCont.yield(welcome)
        }
    }

    func resize(columns: Int, rows: Int) async throws {}
    func closeInput() async { lock.withLock { _didCloseInput = true } }
    func exitStatus() async -> Int32? { exitCode }
    func close() async {
        lock.withLock { _closedCount += 1 }
        outputCont.finish()
        errorsCont.finish()
    }
}

private final class ScreenFakeChainConnection: ChainConnection, @unchecked Sendable {
    let plan = ConnectionPlan(
        jumps: [],
        target: Hop(scope: .target, host: "mac.local", port: 22, username: "me", credential: .password(credentialID: "s1")),
        route: .directTCPIP
    )
    private let lock = NSLock()
    private let execHandler: @Sendable (String) -> (String, Int32)
    private let stderr: String
    private let tcpHandler: @Sendable (String, Int) throws -> any ByteChannel
    private var _lastExecChannel: ScreenFakeByteChannel?

    init(
        execHandler: @escaping @Sendable (String) -> (String, Int32),
        stderr: String = "",
        tcpHandler: @escaping @Sendable (String, Int) throws -> any ByteChannel = { _, _ in ScreenFakeByteChannel(stdout: "") }
    ) {
        self.execHandler = execHandler
        self.stderr = stderr
        self.tcpHandler = tcpHandler
    }

    var lastExecChannel: ScreenFakeByteChannel? { lock.withLock { _lastExecChannel } }

    func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
        ScreenFakeByteChannel(stdout: "")
    }

    func exec(_ command: String) async throws -> any ByteChannel {
        let (stdout, status) = execHandler(command)
        let channel = ScreenFakeByteChannel(stdout: stdout, stderr: stderr, exitCode: status)
        lock.withLock { _lastExecChannel = channel }
        return channel
    }

    func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
        try tcpHandler(host, port)
    }

    func openSFTPStream() async throws -> any ByteChannel {
        ScreenFakeByteChannel(stdout: "")
    }

    func close() async {}
}

private final class RemoteScreenDialCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}
