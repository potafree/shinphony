import Foundation
import ScreenUI
import ShinKitTesting
import ShinL10n
import ShinphonyRemoteScreen
import XCTest

final class ScreenHostHandoffTests: XCTestCase {
    func testLoadAppStatusSurfacesStructuredStateDirectoryError() async throws {
        let remote = FakeHookRemote(
            hookResponses: [["app", "status", "--json"]: #"{"error":"state-dir"}"#],
            portTransports: [:]
        )
        do {
            _ = try await ScreenHostHandoffController(platform: .windows).loadAppStatus(using: remote)
            XCTFail("Expected a structured handoff error")
        } catch let error as ScreenHostHandoffError {
            XCTAssertEqual(error, ScreenHostHandoffError(L10n.Screen.reasonStateDir))
        }
    }

    func testLoadAppStatusPreservesOldHookForUnsupportedCommands() async throws {
        let remote = FakeHookRemote(hookResponses: [:], portTransports: [:])
        for stdout in [#"{"error":"hook_too_old"}"#, #"{"error":"unknown_command"}"#,
                       #"{"error":"Usage"}"#, #"{"error":"UNSUPPORTED"}"#, "usage: app", "[]"] {
            let status = try await ScreenHostHandoffController(platform: .windows)
                .loadAppStatus(using: remote, statusOutput: stdout)
            XCTAssertEqual(status.state, .hookTooOld, stdout)
        }
    }

    func testInstallOutcomeIncludesOnlyBoundedIdentifierErrorCodes() {
        for code in ["app_dir_invalid", "invalid-state-2", String(repeating: "a", count: 64)] {
            let message = HookAppInstallOutcome.errorMessage(for: code)
            XCTAssertEqual(message, L10n.Screen.errRolledBack(" (\(code))"))
        }
        for code in ["secret /Users/alice/path failed", "app_dir_invalid\n", "APP_DIR_INVALID",
                     String(repeating: "a", count: 65), ""] {
            XCTAssertEqual(HookAppInstallOutcome.errorMessage(for: code), L10n.Screen.errRolledBack(""))
        }
        let outcome = HookAppInstallOutcome.parse(stdout: #"{"error":"secret /Users/alice/path failed"}"#)
        XCTAssertFalse(outcome.ok)
        XCTAssertEqual(outcome.message, L10n.Screen.errRolledBack(""))
    }

    /// 1. Generated handoff tickets produce 64-hex token, 16-hex nonce, and redact secrets in string description.
    func testHandoffTicketGenerationProducesValidHexAndRedactsDescription() {
        var counter: UInt8 = 0x10
        let ticket = ScreenHostHandoffTicket.generate { count in
            (0..<count).map { _ in
                defer { counter &+= 1 }
                return counter
            }
        }
        XCTAssertEqual(ticket.token.count, 64)
        XCTAssertEqual(ticket.nonce.count, 16)
        XCTAssertEqual(ticket.description, "ScreenHostHandoffTicket(<redacted>)")
        XCTAssertFalse(ticket.description.contains(ticket.token))
        XCTAssertEqual(ScreenHostHandoffTicket.defaultLoopbackPorts, Array(47310...47319))
    }

    /// 3. Invalid hex tickets are rejected.
    func testInvalidHandoffTicketsAndURLsAreRejected() {
        let validToken = String(repeating: "ab", count: 32)
        let validNonce = String(repeating: "cd", count: 8)

        XCTAssertNil(ScreenHostHandoffTicket(token: "short", nonce: validNonce))
        XCTAssertNil(ScreenHostHandoffTicket(token: validToken.uppercased(), nonce: validNonce))
        XCTAssertNil(ScreenHostHandoffTicket(token: validToken, nonce: "zzzzzzzzzzzzzzzz"))

    }

    /// 4. `screen arm --json` stdin JSON keeps the token off CLI arguments.
    func testMacOpenCommandAndHookArmStdinJSONFormatting() throws {
        let token = String(repeating: "ef", count: 32)
        let nonce = "fedcba9876543210"
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: token, nonce: nonce))

        let armStdin = ticket.armStdinJSON()
        let decoded = try XCTUnwrap(
            JSONSerialization.jsonObject(with: Data(armStdin.utf8)) as? [String: Any]
        )
        XCTAssertEqual(decoded["v"] as? Int, 1)
        XCTAssertEqual(decoded["token"] as? String, token)
        XCTAssertEqual(decoded["nonce"] as? String, nonce)
    }

    /// 5. `HookScreenStatus` parses Hook JSON output, prioritizes active ports, and diagnoses not-ready states.
    func testHookScreenStatusParsingPortPriorityAndNotReadyDiagnostics() throws {
        let stdout = """
        warning: extra log line
        {"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"active","ports":[47314,47311]}
        """
        let status = try XCTUnwrap(HookScreenStatus.parse(stdout: stdout))
        XCTAssertTrue(status.installed)
        XCTAssertTrue(status.running)
        XCTAssertTrue(status.enabled)
        XCTAssertTrue(status.screenPermission)
        XCTAssertTrue(status.inputPermission)
        XCTAssertEqual(status.desktop, "active")
        XCTAssertNil(status.notReadyReason(platform: .macOS))

        let ordered = status.orderedPorts()
        XCTAssertEqual(Array(ordered.prefix(2)), [47314, 47311])
        XCTAssertEqual(ordered.count, 10)

        let missingPerm = HookScreenStatus(
            installed: true,
            running: true,
            enabled: true,
            screenPermission: false,
            inputPermission: true,
            desktop: "active",
            ports: [47310]
        )
        XCTAssertEqual(
            missingPerm.notReadyReason(platform: .macOS),
            "Allow Screen Recording for Shinphony Hook on the Mac: open the Hook App › Remote screen."
        )
    }

    /// 6. `HookAppStatus` labels, explanations, and `HookAppInstallOutcome` error codes match Hook specifications.
    func testHookAppStatusLabelsExplanationsAndInstallOutcomes() {
        let ready = HookAppStatus(state: .ready, version: "0.4.2")
        XCTAssertEqual(ready.shortLabel(platform: .macOS), "Ready · 0.4.2")
        XCTAssertTrue(ready.explanation(platform: .macOS).contains("Remote screen is on"))

        let update = HookAppStatus(state: .updateAvailable, version: "0.4.0", availableVersion: "0.4.2")
        XCTAssertEqual(update.shortLabel(platform: .linux), "Update available")
        XCTAssertTrue(update.explanation(platform: .windows).contains("0.4.2"))

        let installedOutcome = HookAppInstallOutcome.parse(stdout: #"{"installed":true,"version":"0.4.2"}"#)
        XCTAssertTrue(installedOutcome.ok)
        XCTAssertTrue(installedOutcome.message.contains("0.4.2"))

        let busyOutcome = HookAppInstallOutcome.parse(stdout: #"{"error":"screen_session_active"}"#)
        XCTAssertFalse(busyOutcome.ok)
        XCTAssertEqual(busyOutcome.message, "A remote screen session is open. End it, then try again.")
    }

    /// 7. `ScreenHostHandoffController` arms Hook over stdin and discovers the active port answering `Welcome`.
    func testHandoffControllerArmsHookAndDialsRespondingLoopbackPort() async throws {
        let token = String(repeating: "12", count: 32)
        let nonce = "abcdef0123456789"
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: token, nonce: nonce))

        let goodTransport = FakeHandoffLoopbackTransport(respondsWithWelcome: true)
        let deadTransport = FakeHandoffLoopbackTransport(respondsWithWelcome: false)

        let remote = FakeHookRemote(
            hookResponses: [
                ["screen", "status", "--json"]: #"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"active","ports":[47312]}"#,
                ["screen", "arm", "--json"]: #"{"ok":true}"#
            ],
            portTransports: [
                47310: deadTransport,
                47312: goodTransport
            ]
        )

        let handoff = ScreenHostHandoffController(
            platform: .macOS,
            candidatePorts: [47310, 47312]
        )
        let dialed = try await handoff.handoffAndDial(
            using: remote,
            ticket: ticket,
            maxWidth: 1704,
            maxHeight: 1704
        )
        XCTAssertEqual(dialed.port, 47312)
        XCTAssertEqual(dialed.endpoint.token, token)
        XCTAssertTrue(dialed.endpoint.helloSent)
        XCTAssertEqual(remote.lastArmStdin, ticket.armStdinJSON())
        XCTAssertTrue(remote.shellCommands.isEmpty, "Hook arm path must not run `open -g` with token on CLI")
    }

    /// 8. Without Hook, Windows (like every platform, D6) fails with the install message; nothing else runs.
    func testHandoffControllerMacURLFallbackAndWindowsHookRequirement() async throws {
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: String(repeating: "34", count: 32), nonce: "0011223344556677"))
        let winRemote = FakeHookRemote(
            hookResponses: [
                ["screen", "status", "--json"]: #"{"hook":"none"}"#
            ],
            portTransports: [:]
        )
        let winHandoff = ScreenHostHandoffController(platform: .windows, candidatePorts: [47310])
        do {
            _ = try await winHandoff.handoffAndDial(using: winRemote, ticket: ticket)
            XCTFail("Windows without Hook must fail with install message")
        } catch let error as ScreenHostHandoffError {
            XCTAssertTrue(error.message.contains("Install Hook"))
        }
        XCTAssertEqual(winRemote.forwardsOpened, [])
    }

    // MARK: - L1-A (iter-20261221-131): cold-launch port-scan retry and fragmented pre-auth replay

    private static let readyStatus = #"{"v":1,"installed":true,"running":true,"enabled":true,"permissions":{"screen":true,"input":true},"desktop":"active","ports":[47310]}"#

    /// Runs `handoffAndDial` while advancing `clock` by the scan interval each time the scan sleeps.
    @MainActor
    private func driveScan(
        _ handoff: ScreenHostHandoffController,
        remote: ColdLaunchHookRemote,
        clock: ManualClock,
        ticket: ScreenHostHandoffTicket
    ) async throws -> Result<(port: Int, endpoint: ScreenDialEndpoint), ScreenHostHandoffError> {
        let task = Task { () -> Result<(port: Int, endpoint: ScreenDialEndpoint), ScreenHostHandoffError> in
            do {
                return .success(try await handoff.handoffAndDial(using: remote, ticket: ticket))
            } catch let error as ScreenHostHandoffError {
                return .failure(error)
            } catch {
                return .failure(ScreenHostHandoffError("\(error)"))
            }
        }
        let done = TaskDoneFlag()
        Task { _ = await task.value; done.set() }
        let deadline = Date().addingTimeInterval(10)
        while !done.isSet {
            guard Date() < deadline else {
                task.cancel()
                throw ScreenTestWaitError.timedOut
            }
            if clock.sleeperCount >= 1 {
                clock.advance(by: .milliseconds(500))
            }
            try await Task.sleep(nanoseconds: 1_000_000)
        }
        return await task.value
    }

    @MainActor
    func testHandoffPortScanRetriesRangeEvery500msUpTo15Seconds() async throws {
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: String(repeating: "56", count: 32), nonce: "0123456789abcdef"))

        // Cold-launched Hook App: `screen arm` acked, but port 47310 refuses for the first 1.2 s.
        let clock = ManualClock()
        let remote = ColdLaunchHookRemote(
            status: Self.readyStatus,
            clock: clock,
            refuseUntil: .milliseconds(1_200),
            reply: [ScreenHostMessage.accepted.encoded(), ScreenHostMessage.welcome(version: 1, width: 1440, height: 900, codec: .hevc).encoded()]
        )
        let handoff = ScreenHostHandoffController(platform: .macOS, candidatePorts: [47310], clock: clock)
        let result = try await driveScan(handoff, remote: remote, clock: clock, ticket: ticket)
        let dialed = try result.get()
        print("SCREEN_PORT_SCAN coldLaunch passes=\(remote.dialAttempts) succeededAt=\(clock.uptime)")
        XCTAssertEqual(dialed.port, 47310)
        XCTAssertTrue(dialed.endpoint.helloSent)
        XCTAssertEqual(clock.uptime, .milliseconds(1_500), "answered on pass 3 (0-based), t = 1.5 s")
        XCTAssertEqual(remote.dialAttempts, 4)

        // Never reachable: gives up cleanly at 15 s with the Hook App message.
        let deadClock = ManualClock()
        let deadRemote = ColdLaunchHookRemote(status: Self.readyStatus, clock: deadClock, refuseUntil: .seconds(3_600), reply: [])
        let deadHandoff = ScreenHostHandoffController(platform: .macOS, candidatePorts: [47310], clock: deadClock)
        let deadResult = try await driveScan(deadHandoff, remote: deadRemote, clock: deadClock, ticket: ticket)
        print("SCREEN_PORT_SCAN unreachable passes=\(deadRemote.dialAttempts) gaveUpAt=\(deadClock.uptime)")
        guard case let .failure(error) = deadResult else {
            return XCTFail("an unreachable host must fail")
        }
        XCTAssertTrue(error.message.contains("did not answer"), error.message)
        XCTAssertEqual(deadClock.uptime, .seconds(15))
        XCTAssertEqual(deadRemote.dialAttempts, 31, "one pass every 0.5 s from 0 s to 15 s")
    }

    @MainActor
    func testReplayableTransportHandlesFragmented5ByteHeaderAndMidHeaderEOF() async throws {
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: String(repeating: "78", count: 32), nonce: "fedcba9876543210"))
        var stream = ScreenHostMessage.accepted.encoded()
        stream.append(ScreenHostMessage.welcome(version: 1, width: 1440, height: 900, codec: .hevc).encoded())
        stream.append(ScreenHostMessage.cursor(x: 10, y: 20, visible: true).encoded())

        // 1 byte at a time; the downstream's first replayed chunk makes the host push one more chunk at once.
        let late = ScreenHostMessage.desktopState(.active).encoded()
        let fragmented = FragmentingLoopbackTransport(chunks: stream.map { Data([$0]) }, lateChunk: late)
        let remote = FakeHookRemote(
            hookResponses: [
                ["screen", "status", "--json"]: Self.readyStatus,
                ["screen", "arm", "--json"]: #"{"ok":true}"#
            ],
            portTransports: [:],
            customTransports: [47310: fragmented]
        )
        let handoff = ScreenHostHandoffController(platform: .macOS, candidatePorts: [47310], portScanWindow: .zero)
        let dialed = try await handoff.handoffAndDial(using: remote, ticket: ticket)
        XCTAssertEqual(dialed.port, 47310)

        let received = ReceivedBytes()
        fragmented.onFirstDownstreamChunk = { [unowned fragmented] in fragmented.pushLate() }
        dialed.endpoint.transport.start(
            onReceive: { chunk in
                received.append(chunk)
                fragmented.noteDownstream()
            },
            onClose: { _ in }
        )
        var expected = stream
        expected.append(late)
        try await waitUntilMain { received.bytes.count >= expected.count }
        print("SCREEN_REPLAY fragmented bytes=\(received.bytes.count) exact=\(received.bytes == expected)")
        XCTAssertEqual(received.bytes, expected, "100% byte-exact replay, in order")

        // EOF after 3 header bytes: the probe fails cleanly (no hang, no leaked continuation).
        let truncated = FragmentingLoopbackTransport(chunks: [Data(stream.prefix(3))], lateChunk: nil, closeAfterChunks: true)
        let truncatedRemote = FakeHookRemote(
            hookResponses: [
                ["screen", "status", "--json"]: Self.readyStatus,
                ["screen", "arm", "--json"]: #"{"ok":true}"#
            ],
            portTransports: [:],
            customTransports: [47310: truncated]
        )
        let started = Date()
        do {
            _ = try await ScreenHostHandoffController(platform: .macOS, candidatePorts: [47310], portScanWindow: .zero)
                .handoffAndDial(using: truncatedRemote, ticket: ticket)
            XCTFail("a mid-header EOF must fail the probe")
        } catch let error as ScreenHostHandoffError {
            XCTAssertTrue(error.message.contains("did not answer"), error.message)
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 1.0, "EOF ends the probe at once, not by its timeout")
        XCTAssertTrue(truncated.isClosed)
    }

    // MARK: - L1-D (iter-20261221-131, PR-A3): 3-platform copy and no macOS URL fallback

    /// Every `screen arm` refusal code the Hook CLI (`screen_cli.go`) and the client know about.
    static let armRefusalCodes = [
        "not-installed", "host-off", "permission-missing", "locked", "no-desktop", "timeout", "state-dir", "bad-request"
    ]
    /// The Mac host's Bye texts (`ScreenHostClientSession.message(for:)`), as the client receives them.
    static let byeFixtures: [(ScreenHostByeReason, String)] = [
        (.auth, "Sign-in failed"),
        (.busy, "Screen host is busy"),
        (.hostStopped, "Screen host stopped"),
        (.protocolError, "Disconnected"),
        (.permissionMissing, "Screen Recording is not allowed on the Mac")
    ]

    func testPlatformClassificationFromUname() {
        XCTAssertEqual(ScreenHostPlatform(uname: "Darwin"), .macOS)
        XCTAssertEqual(ScreenHostPlatform(uname: "Windows"), .windows)
        XCTAssertEqual(ScreenHostPlatform(uname: "Linux"), .linux, "a Linux host must never be treated as a Mac")
        XCTAssertEqual(ScreenHostPlatform(uname: "linux"), .linux)
        XCTAssertEqual(ScreenHostPlatform(uname: nil), .unknown)
        XCTAssertEqual(ScreenHostPlatform(uname: "FreeBSD"), .unknown)
    }

    func testPlatformCopyMatrixForMacOSWindowsAndLinuxCoversAllStatesAndReasons() throws {
        XCTAssertEqual(HookAppState.allCases.count, 8)
        XCTAssertEqual(Self.armRefusalCodes.count, 8)
        XCTAssertEqual(Self.byeFixtures.count, 5)
        let grantsStatus = HookScreenStatus(
            installed: true, running: true, enabled: true, screenPermission: false, inputPermission: false,
            desktop: "active", ports: [47310]
        )
        for platform in ScreenHostPlatform.allCases {
            var texts: [String] = []
            for state in HookAppState.allCases {
                let status = HookAppStatus(state: state, version: "0.5.0", availableVersion: "0.5.1", screenStatus: grantsStatus)
                texts.append(status.shortLabel(platform: platform))
                texts.append(status.explanation(platform: platform))
            }
            for code in Self.armRefusalCodes {
                let text = HookScreenStatus.reasonMessage(code, platform: platform)
                XCTAssertFalse(text.isEmpty)
                texts.append(text)
            }
            for (reason, hostText) in Self.byeFixtures {
                texts.append(ScreenHostPlatform.byeMessage(for: reason, hostMessage: hostText, platform: platform))
            }
            texts.append(platform.inputBlockedMessage)

            if platform != .macOS {
                for text in texts {
                    XCTAssertFalse(text.contains("Mac"), "\(platform): \(text)")
                    XCTAssertFalse(text.contains("Screen Recording"), "\(platform): \(text)")
                }
            }
            if platform == .linux {
                for text in texts {
                    XCTAssertFalse(text.contains("Accessibility"), "linux: \(text)")
                }
                let grants = HookAppStatus(state: .needsGrants).explanation(platform: .linux)
                XCTAssertTrue(grants.contains("Desktop Portal"), grants)
                let missing = HookScreenStatus.reasonMessage("permission-missing", platform: .linux)
                XCTAssertTrue(missing.contains("Desktop Portal"), missing)
                let headless = HookScreenStatus.reasonMessage("no-desktop", platform: .linux)
                XCTAssertTrue(headless.contains("desktop session"), headless)
                XCTAssertTrue(headless.contains("Terminal"), "headless copy says SSH features keep working: \(headless)")
                let bye = ScreenHostPlatform.byeMessage(
                    for: .permissionMissing, hostMessage: "Screen Recording is not allowed on the Mac", platform: .linux)
                XCTAssertTrue(bye.contains("Desktop Portal"), bye)
            }
            if platform == .windows {
                XCTAssertTrue(platform.inputBlockedMessage.contains("administrator"), platform.inputBlockedMessage)
            }
        }
        // macOS keeps its exact copy.
        XCTAssertEqual(
            HookScreenStatus.reasonMessage("permission-missing", platform: .macOS),
            "Allow Screen Recording for Shinphony Hook on the Mac: open the Hook App › Remote screen."
        )
        XCTAssertEqual(
            ScreenHostPlatform.byeMessage(
                for: .permissionMissing, hostMessage: "Confirm screen recording on the Mac, then connect again",
                platform: .macOS),
            "Confirm screen recording on the Mac, then connect again"
        )
        XCTAssertTrue(ScreenHostPlatform.headlessGuidance.contains("desktop session"))
        XCTAssertTrue(ScreenHostPlatform.headlessGuidance.contains("macOS, Windows, or Linux"))
    }

    func testLinuxNeverAttemptsMacOpenURLFallback() async throws {
        let ticket = try XCTUnwrap(ScreenHostHandoffTicket(token: String(repeating: "78", count: 32), nonce: "0123456789abcdef"))
        let cases: [(String, String)] = [
            (#"{"hook":"none"}"#, "Install Hook on this computer to use Remote screen (Add computer)."),
            ("bash: shinphony-hook: command not found", "Update Hook on this computer to use Remote screen.")
        ]
        for platform in [ScreenHostPlatform.linux, .macOS, .unknown] {
            for (statusOut, expected) in cases {
                let remote = FakeHookRemote(
                    hookResponses: [["screen", "status", "--json"]: statusOut],
                    portTransports: [47310: FakeHandoffLoopbackTransport(respondsWithWelcome: true)]
                )
                let handoff = ScreenHostHandoffController(platform: platform, candidatePorts: [47310], portScanWindow: .zero)
                do {
                    _ = try await handoff.handoffAndDial(using: remote, ticket: ticket)
                    XCTFail("\(platform): a missing or old Hook must not connect")
                } catch let error as ScreenHostHandoffError {
                    XCTAssertEqual(error.message, expected, "\(platform)")
                }
                XCTAssertEqual(remote.shellCommands.count, 0, "\(platform): no `open -g` fallback")
                XCTAssertEqual(remote.forwardsOpened, [], "\(platform): no loopback dial without Hook")
                XCTAssertEqual(remote.hookCommands, [["screen", "status", "--json"]], "\(platform)")
            }
        }
    }
}

private final class TaskDoneFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

private final class ReceivedBytes: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    var bytes: Data { lock.withLock { data } }
    func append(_ chunk: Data) { lock.withLock { data.append(chunk) } }
}

/// Answers Hello with `chunks` one callback each (fragmented pre-auth bytes); `pushLate()` delivers one more.
private final class FragmentingLoopbackTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let chunks: [Data]
    private let lateChunk: Data?
    private let closeAfterChunks: Bool
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private var closed = false
    private var downstreamChunks = 0
    var onFirstDownstreamChunk: (() -> Void)?

    init(chunks: [Data], lateChunk: Data?, closeAfterChunks: Bool = false) {
        self.chunks = chunks
        self.lateChunk = lateChunk
        self.closeAfterChunks = closeAfterChunks
    }

    var isClosed: Bool { lock.withLock { closed } }

    func start(onReceive: @escaping @Sendable (Data) -> Void, onClose: @escaping @Sendable (String?) -> Void) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {
        guard let messages = try? ScreenHostReader().feed(data),
              messages.contains(where: { if case .hello = $0 { return true } else { return false } }) else { return }
        for chunk in chunks {
            let cb = lock.withLock { closed ? nil : onReceive }
            cb?(chunk)
        }
        if closeAfterChunks {
            let cb = lock.withLock { closed ? nil : onClose }
            cb?("EOF")
        }
    }

    func pushLate() {
        guard let lateChunk else { return }
        let cb = lock.withLock { closed ? nil : onReceive }
        cb?(lateChunk)
    }

    /// Called from the downstream handler: the first chunk the session sees triggers `onFirstDownstreamChunk`.
    func noteDownstream() {
        let fire: (() -> Void)? = lock.withLock {
            downstreamChunks += 1
            return downstreamChunks == 1 ? onFirstDownstreamChunk : nil
        }
        fire?()
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }
}

/// `screen status` / `screen arm` succeed; the loopback port refuses until `refuseUntil` of `clock` time.
private final class ColdLaunchHookRemote: ScreenHostRemoteTransporting, @unchecked Sendable {
    private let lock = NSLock()
    private let status: String
    private let clock: ManualClock
    private let refuseUntil: Duration
    private let reply: [Data]
    private var attempts = 0

    init(status: String, clock: ManualClock, refuseUntil: Duration, reply: [Data]) {
        self.status = status
        self.clock = clock
        self.refuseUntil = refuseUntil
        self.reply = reply
    }

    var dialAttempts: Int { lock.withLock { attempts } }

    func runHookCommand(_ args: [String], stdin: String?) async throws -> String {
        args.contains("arm") ? #"{"ok":true}"# : status
    }

    func openLoopbackForward(port: Int) async throws -> any ScreenByteTransport {
        lock.withLock { attempts += 1 }
        guard clock.uptime >= refuseUntil else {
            throw ScreenHostHandoffError("connection refused on \(port)")
        }
        return FragmentingLoopbackTransport(chunks: reply, lateChunk: nil)
    }
}

private final class FakeHandoffLoopbackTransport: ScreenByteTransport, @unchecked Sendable {
    private let lock = NSLock()
    private let respondsWithWelcome: Bool
    private var onReceive: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (String?) -> Void)?
    private var closed = false

    init(respondsWithWelcome: Bool) {
        self.respondsWithWelcome = respondsWithWelcome
    }

    func start(
        onReceive: @escaping @Sendable (Data) -> Void,
        onClose: @escaping @Sendable (String?) -> Void
    ) {
        lock.withLock {
            self.onReceive = onReceive
            self.onClose = onClose
        }
    }

    func send(_ data: Data) {
        let reader = ScreenHostReader()
        guard let messages = try? reader.feed(data),
              messages.contains(where: {
                  if case .hello = $0 { return true }
                  return false
              }) else { return }

        if respondsWithWelcome {
            let cb = lock.withLock { closed ? nil : onReceive }
            cb?(ScreenHostMessage.welcome(version: 1, width: 1440, height: 900, codec: .hevc).encoded())
        } else {
            let closeCB = lock.withLock { () -> (@Sendable (String?) -> Void)? in
                closed = true
                return onClose
            }
            closeCB?("refused")
        }
    }

    func close() {
        lock.withLock {
            closed = true
            onReceive = nil
            onClose = nil
        }
    }
}

private final class FakeHookRemote: ScreenHostRemoteTransporting, @unchecked Sendable {
    private let lock = NSLock()
    private let hookResponses: [[String]: String]
    private let shellOutput: String
    private let portTransports: [Int: FakeHandoffLoopbackTransport]
    private let customTransports: [Int: any ScreenByteTransport]

    private(set) var lastArmStdin: String?
    private(set) var shellCommands: [String] = []
    private(set) var hookCommands: [[String]] = []
    private(set) var forwardsOpened: [Int] = []

    init(
        hookResponses: [[String]: String],
        shellOutput: String = "shinphony-open:0\n",
        portTransports: [Int: FakeHandoffLoopbackTransport],
        customTransports: [Int: any ScreenByteTransport] = [:]
    ) {
        self.hookResponses = hookResponses
        self.shellOutput = shellOutput
        self.portTransports = portTransports
        self.customTransports = customTransports
    }

    func runHookCommand(_ args: [String], stdin: String?) async throws -> String {
        lock.withLock {
            hookCommands.append(args)
            if args.contains("arm") {
                lastArmStdin = stdin
            }
        }
        return hookResponses[args] ?? ""
    }

    func runShellCommand(_ command: String) async throws -> String {
        lock.withLock {
            shellCommands.append(command)
        }
        return shellOutput
    }

    func openLoopbackForward(port: Int) async throws -> any ScreenByteTransport {
        lock.withLock { forwardsOpened.append(port) }
        if let custom = customTransports[port] {
            return custom
        }
        guard let transport = portTransports[port] else {
            throw ScreenHostHandoffError("connection refused on \(port)")
        }
        return transport
    }
}
