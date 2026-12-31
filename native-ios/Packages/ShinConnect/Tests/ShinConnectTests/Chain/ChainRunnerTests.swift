import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import XCTest

final class ChainRunnerTests: XCTestCase {
    private actor Log {
        private(set) var events: [String] = []
        func add(_ event: String) { events.append(event) }
    }

    private struct FakeHopSession: HopSession {
        let hop: Hop
        let log: Log
        let accepted: [HopScope: String]

        func authenticate(_ hop: Hop, with secret: HopSecret) async throws {
            guard case .password(let password) = secret else { throw ConnectFailure(hop: hop.scope, stage: .session, cause: .authRejected) }
            await log.add("auth \(Self.name(hop.scope)) \(password)")
            guard accepted[hop.scope] == password else {
                throw ConnectFailure(hop: hop.scope, stage: .session, cause: .authRejected)
            }
        }

        func exec(_ command: String, pty: ShellRequest?) async throws -> any ByteChannel {
            await log.add("exec \(Self.name(hop.scope)) pty=\(pty != nil) \(command)")
            return FakeByteChannel()
        }

        func openShell(_ request: ShellRequest) async throws -> any ByteChannel {
            await log.add("shell \(Self.name(hop.scope))")
            return FakeByteChannel()
        }

        func openTCPStream(host: String, port: Int) async throws -> any ByteChannel {
            await log.add("tcp \(Self.name(hop.scope)) \(host):\(port)")
            return FakeByteChannel()
        }

        func openSFTPStream() async throws -> any ByteChannel {
            await log.add("sftp \(Self.name(hop.scope))")
            return FakeByteChannel()
        }

        func close() async {
            await log.add("close \(Self.name(hop.scope))")
        }

        static func name(_ scope: HopScope) -> String {
            switch scope {
            case .target: "target"
            case .jump(let index): "jump\(index)"
            }
        }
    }

    private struct FakeDialer: HopDialer {
        let log: Log
        var accepted: [HopScope: String] = [:]
        var handshakeFailures: [HopScope: ConnectCause] = [:]

        func handshake(
            _ hop: Hop, via previous: (any HopSession)?, hostKeyAlgorithms: [String],
            verify: @escaping @Sendable (PresentedHostKey) async -> Bool
        ) async throws -> any HopSession {
            let via = (previous as? FakeHopSession).map { FakeHopSession.name($0.hop.scope) } ?? "phone"
            await log.add("dial \(FakeHopSession.name(hop.scope)) via \(via)")
            if !hostKeyAlgorithms.isEmpty {
                await log.add("prefer \(FakeHopSession.name(hop.scope)) \(hostKeyAlgorithms.joined(separator: ","))")
            }
            if let cause = handshakeFailures[hop.scope] {
                throw ConnectFailure(hop: hop.scope, stage: .session, cause: cause)
            }
            let key = PresentedHostKey(algorithm: "ssh-ed25519", fingerprint: "SHA256:\(FakeHopSession.name(hop.scope))")
            guard await verify(key) else {
                throw ConnectFailure(hop: hop.scope, stage: .session, cause: .hostKeySignature)
            }
            await log.add("hostkey ok \(FakeHopSession.name(hop.scope))")
            return FakeHopSession(hop: hop, log: log, accepted: accepted)
        }
    }

    private actor GatedSecrets: HopSecrets {
        private let log: Log
        private let answers: [HopCredential: SecretLookup]
        init(log: Log, answers: [HopCredential: SecretLookup]) {
            self.log = log
            self.answers = answers
        }

        func secret(for hop: Hop) async -> SecretLookup {
            await log.add("read \(FakeHopSession.name(hop.scope))")
            return answers[hop.credential] ?? .failed(.passwordUnavailable)
        }
    }

    private func passwordPlan(route: LastHopRoute = .directTCPIP) -> ConnectionPlan {
        ConnectionPlan(
            jumps: [
                Hop(scope: .jump(index: 0), host: "127.0.0.1", port: 2201, username: "example",
                    credential: .password(credentialID: "hop0")),
                Hop(scope: .jump(index: 1), host: "127.0.0.1", port: 2202, username: "example",
                    credential: .password(credentialID: "hop1")),
            ],
            target: Hop(scope: .target, host: "127.0.0.1", port: 2203, username: "example",
                        credential: route == .jumpHostSSH ? .jumpHostLogin : .password(credentialID: "target")),
            route: route
        )
    }

    private let passwords: [HopCredential: SecretLookup] = [
        .password(credentialID: "hop0"): .ready(.password("hop0-secret")),
        .password(credentialID: "hop1"): .ready(.password("hop1-secret")),
        .password(credentialID: "target"): .ready(.password("target-secret")),
    ]

    private let accepted: [HopScope: String] = [
        .jump(index: 0): "hop0-secret", .jump(index: 1): "hop1-secret", .target: "target-secret",
    ]

    func testRealFinalTargetPasswordProofNoneNone() async throws {
        let log = Log()
        let runner = ChainRunner(dialer: FakeDialer(log: log, accepted: accepted), clock: ManualClock())
        let outcome = await runner.connect(
            passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
            secrets: GatedSecrets(log: log, answers: passwords))
        guard case .connected(let connection) = outcome else { return XCTFail("expected a connection: \(outcome)") }
        let events = await log.events
        XCTAssertEqual(events, [
            "dial jump0 via phone", "hostkey ok jump0", "read jump0", "auth jump0 hop0-secret",
            "dial jump1 via jump0", "hostkey ok jump1", "read jump1", "auth jump1 hop1-secret",
            "dial target via jump1", "hostkey ok target", "read target", "auth target target-secret",
        ])
        for event in events where event.hasPrefix("auth jump") {
            XCTAssertFalse(event.contains("target-secret"), event)
        }
        await connection.close()
        let closing = await log.events.suffix(3)
        XCTAssertEqual(Array(closing), ["close target", "close jump1", "close jump0"])

        let wrongLog = Log()
        var wrong = passwords
        wrong[.password(credentialID: "target")] = .ready(.password("wrong-example-password"))
        let refused = await ChainRunner(dialer: FakeDialer(log: wrongLog, accepted: accepted), clock: ManualClock())
            .connect(passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                     secrets: GatedSecrets(log: wrongLog, answers: wrong))
        guard case .failed(let failure) = refused else { return XCTFail("expected a failure: \(refused)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .authRejected))
        XCTAssertFalse(failure.isJump)
        let wrongEvents = await wrongLog.events
        XCTAssertEqual(wrongEvents.filter { $0.hasPrefix("close") }, ["close target", "close jump1", "close jump0"])
    }

    /// #728: each hop is dialled asking for the key types already trusted for it first.
    func testEachHopIsDialledWithItsTrustedHostKeyTypes() async throws {
        let log = Log()
        let runner = ChainRunner(dialer: FakeDialer(log: log, accepted: accepted), clock: ManualClock())
        let hostKeys = ScriptedHopHostKeys(verdict: .trusted, hostKeyAlgorithms: [
            .jump(index: 0): ["ssh-ed25519"], .target: ["ssh-ed25519", "ecdsa-sha2-nistp256"],
        ])
        let outcome = await runner.connect(
            passwordPlan(), hostKeys: hostKeys, secrets: GatedSecrets(log: log, answers: passwords))
        guard case .connected(let connection) = outcome else { return XCTFail("expected a connection: \(outcome)") }
        let prefers = await log.events.filter { $0.hasPrefix("prefer") }
        XCTAssertEqual(prefers, ["prefer jump0 ssh-ed25519", "prefer target ssh-ed25519,ecdsa-sha2-nistp256"])
        await connection.close()
    }

    func testRealSSHProtectedReadsIgnoreOrdinaryCachedShadowCredentialsAndFollowHostTrust() async throws {
        let log = Log()
        let dialer = FakeDialer(log: log, accepted: accepted)
        let runner = ChainRunner(dialer: dialer, clock: ManualClock())
        let silent = await runner.connect(
            passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
            secrets: GatedSecrets(log: log, answers: [
                .password(credentialID: "hop0"): .needsUser,
                .password(credentialID: "target"): .ready(.password("target-secret")),
            ]))
        guard case .needsUser(let scope) = silent else { return XCTFail("expected needsUser: \(silent)") }
        XCTAssertEqual(scope, .jump(index: 0))
        let silentEvents = await log.events
        XCTAssertEqual(silentEvents, ["dial jump0 via phone", "hostkey ok jump0", "read jump0", "close jump0"])

        let untrusted = Log()
        let hostKeys = ScriptedHopHostKeys(verdict: .trusted, overrides: [.jump(index: 1): .needsUser])
        let unverified = await ChainRunner(dialer: FakeDialer(log: untrusted, accepted: accepted), clock: ManualClock())
            .connect(passwordPlan(), hostKeys: hostKeys, secrets: GatedSecrets(log: untrusted, answers: passwords))
        guard case .needsUser(.jump(index: 1)) = unverified else { return XCTFail("expected needsUser: \(unverified)") }
        let untrustedEvents = await untrusted.events
        XCTAssertFalse(untrustedEvents.contains("read jump1"))
        XCTAssertFalse(untrustedEvents.contains("read target"))

        for attempt in 0..<2 {
            let attemptLog = Log()
            let outcome = await ChainRunner(dialer: FakeDialer(log: attemptLog, accepted: accepted), clock: ManualClock())
                .connect(passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                         secrets: GatedSecrets(log: attemptLog, answers: passwords))
            guard case .connected = outcome else { return XCTFail("attempt \(attempt): \(outcome)") }
            let reads = await attemptLog.events.filter { $0.hasPrefix("read") }
            XCTAssertEqual(reads, ["read jump0", "read jump1", "read target"], "no plaintext cache across connections")
        }

        let rejectLog = Log()
        var rejecting = passwords
        rejecting[.password(credentialID: "target")] = .failed(.unlockUnavailable)
        let rejected = await ChainRunner(dialer: FakeDialer(log: rejectLog, accepted: accepted), clock: ManualClock())
            .connect(passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                     secrets: GatedSecrets(log: rejectLog, answers: rejecting))
        guard case .failed(let failure) = rejected else { return XCTFail("expected a failure: \(rejected)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .unlockUnavailable))
        XCTAssertTrue(failure.isLocal)
        XCTAssertFalse(failure.isJump)

        let cancelLog = Log()
        var cancelling = passwords
        cancelling[.password(credentialID: "hop1")] = .cancelled
        let cancelled = await ChainRunner(dialer: FakeDialer(log: cancelLog, accepted: accepted), clock: ManualClock())
            .connect(passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                     secrets: GatedSecrets(log: cancelLog, answers: cancelling))
        guard case .cancelled = cancelled else { return XCTFail("a dismissed unlock is not a failure: \(cancelled)") }
    }

    func testAChangedHostKeySaysSo() async throws {
        let log = Log()
        let hostKeys = ScriptedHopHostKeys(verdict: .trusted, overrides: [.target: .rejected(.hostKeyChanged)])
        let outcome = await ChainRunner(dialer: FakeDialer(log: log, accepted: accepted), clock: ManualClock())
            .connect(passwordPlan(), hostKeys: hostKeys, secrets: GatedSecrets(log: log, answers: passwords))
        guard case .failed(let failure) = outcome else { return XCTFail("expected a failure: \(outcome)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .hostKeyChanged))
        let events = await log.events
        XCTAssertFalse(events.contains("read target"))
        let asked = await hostKeys.asked
        XCTAssertEqual(asked, [.jump(index: 0), .jump(index: 1), .target])
    }

    func testAJumpFailureIsScopedToThatJump() async throws {
        let log = Log()
        let outcome = await ChainRunner(
            dialer: FakeDialer(log: log, accepted: accepted, handshakeFailures: [.jump(index: 1): .refused]),
            clock: ManualClock()
        ).connect(passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                  secrets: GatedSecrets(log: log, answers: passwords))
        guard case .failed(let failure) = outcome else { return XCTFail("expected a failure: \(outcome)") }
        XCTAssertEqual(failure.code, "jump_refused")
        XCTAssertEqual(failure.hop, .jump(index: 1))
    }

    func testJumpHostSSHRouteRunsTheTargetCommandsOnTheLastJump() async throws {
        let log = Log()
        let plan = passwordPlan(route: .jumpHostSSH)
        let outcome = await ChainRunner(dialer: FakeDialer(log: log, accepted: accepted), clock: ManualClock())
            .connect(plan, hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                     secrets: GatedSecrets(log: log, answers: passwords))
        guard case .connected(let connection) = outcome else { return XCTFail("expected a connection: \(outcome)") }
        let target = JumpHostTarget(host: "127.0.0.1", port: 2203, username: "example", jumpName: "")
        _ = try await connection.openShell(ShellRequest(startupCommand: "tmux attach"))
        _ = try await connection.exec("hc ls")
        _ = try await connection.openSFTPStream()
        let events = await log.events
        XCTAssertFalse(events.contains { $0.contains("target") }, "nothing from this device reaches the target")
        XCTAssertEqual(events.suffix(3), [
            "exec jump1 pty=true \(try target.shellCommand(startupCommand: "tmux attach"))",
            "exec jump1 pty=false \(try target.sidebandCommand("hc ls"))",
            "exec jump1 pty=false \(try target.sftpCommand())",
        ])
    }

    func testDirectRouteOpensChannelsOnTheTarget() async throws {
        let log = Log()
        let outcome = await ChainRunner(dialer: FakeDialer(log: log, accepted: accepted), clock: ManualClock())
            .connect(passwordPlan(), hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                     secrets: GatedSecrets(log: log, answers: passwords))
        guard case .connected(let connection) = outcome else { return XCTFail("expected a connection: \(outcome)") }
        _ = try await connection.openShell(ShellRequest())
        _ = try await connection.exec("true")
        _ = try await connection.openTCPStream(host: "127.0.0.1", port: 8080)
        let events = await log.events
        XCTAssertEqual(events.suffix(3), ["shell target", "exec target pty=false true", "tcp target 127.0.0.1:8080"])
    }

    func testCancellationClosesWhatWasOpened() async throws {
        let log = Log()
        let accepted = self.accepted
        let passwords = self.passwords
        let plan = passwordPlan()
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await ChainRunner(dialer: FakeDialer(log: log, accepted: accepted), clock: ManualClock())
                .connect(plan, hostKeys: ScriptedHopHostKeys(verdict: .trusted),
                         secrets: GatedSecrets(log: log, answers: passwords))
        }
        guard case .cancelled = await task.value else { return XCTFail("expected cancelled") }
        let events = await log.events
        XCTAssertEqual(events.filter { $0.hasPrefix("dial") }.count, events.filter { $0.hasPrefix("close") }.count)
    }
}
