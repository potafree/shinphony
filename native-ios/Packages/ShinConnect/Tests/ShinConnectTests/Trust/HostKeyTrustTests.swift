import Foundation
import ShinConnect
import ShinConnectTesting
import ShinKit
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest

final class HostKeyTrustTests: XCTestCase {
    private let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))

    private func trust(
        _ records: any KnownHostRecords, _ prompt: NotedPrompt, intent: ConnectIntent = .interactive,
        userWait: PausingUserWaitClock? = nil
    ) -> HostKeyTrust {
        HostKeyTrust(records: records, prompt: prompt, intent: intent,
                     userWait: userWait ?? PausingUserWaitClock(clock: clock), clock: clock)
    }

    private func onlyTarget() -> ConnectionPlan {
        ConnectionPlan(jumps: [], target: TrustFixture.target, route: .directTCPIP)
    }

    func testALateTrustAfterTheHostDroppedIsSavedAndRetriedOnce() async throws {
        for inAttempt in [false, true] {
            let (records, _) = await TrustFixture.records()
            let userWait = PausingUserWaitClock(clock: clock)
            let prompt = NotedPrompt(.trust) { [clock] _ in clock.advance(by: .seconds(3)) }
            let hostKeys = trust(records, prompt, userWait: userWait)
            let log = DialLog(dropAfterVerify: [.target: 1])
            let connect = TrustedChainConnect(
                connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock), trust: hostKeys
            )
            let plan = onlyTarget()
            let secrets = TrustFixture.secrets()
            let outcome = inAttempt
                ? try await userWait.run(within: .seconds(2)) { await connect.connect(plan, secrets: secrets) }
                : await connect.connect(plan, secrets: secrets)
            guard case .connected(let connection) = outcome else { return XCTFail("\(inAttempt): \(outcome)") }
            await connection.close()
            let questions = await prompt.questions
            XCTAssertEqual(questions.map(\.fingerprint), ["SHA256:target-key"], "the user is asked once")
            let book = await TrustFixture.book(records)
            XCTAssertEqual(book?.entries.map(\.fingerprint), ["SHA256:target-key"])
            let dials = await log.dials
            XCTAssertEqual(dials, [.target, .target], "one automatic retry after the trust")
        }
    }

    func testALateRejectSavesNothingAndReportsTheRejectedKey() async {
        let (records, backend) = await TrustFixture.records()
        let prompt = NotedPrompt(.reject) { [clock] _ in clock.advance(by: .seconds(3)) }
        let log = DialLog(dropAfterVerify: [.target: 1])
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock), trust: trust(records, prompt)
        )
        let outcome = await connect.connect(onlyTarget(), secrets: TrustFixture.secrets())
        guard case .failed(let failure) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .hostKeyUntrusted))
        let questions = await prompt.questions
        XCTAssertEqual(questions.map(\.fingerprint), ["SHA256:target-key"])
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
        let dials = await log.dials
        XCTAssertEqual(dials, [.target], "a rejected key is not retried")
    }

    func testAKeyTrustedElsewhereWhileTheDialogWaitedIsNotOverwritten() async {
        let (records, _) = await TrustFixture.records()
        let other = KnownHostBook().trusting(host: "target.example", port: 2222, algorithm: "ssh-ed25519",
                                             fingerprint: "SHA256:other-key", trustedAt: clock.wallTime)
        let prompt = NotedPrompt(.trust) { _ in _ = await records.save(other) }
        let log = DialLog(dropAfterVerify: [:])
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock), trust: trust(records, prompt)
        )
        let outcome = await connect.connect(onlyTarget(), secrets: TrustFixture.secrets())
        guard case .failed(let failure) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(failure.cause, .hostKeyChanged)
        XCTAssertEqual(failure.hop, .target)
        let asked = await prompt.questions.count
        XCTAssertEqual(asked, 1)
        let book = await TrustFixture.book(records)
        XCTAssertEqual(book, other)
        let dials = await log.dials
        XCTAssertEqual(dials, [.target])
    }

    func testTimeInTheHostKeyDialogDoesNotCountTowardTheConnectDeadline() async throws {
        let (records, _) = await TrustFixture.records()
        let userWait = PausingUserWaitClock(clock: clock)
        let prompt = NotedPrompt(.trust) { [clock] _ in
            XCTAssertTrue(userWait.isWaitingForUser, "the prompt runs inside userWait")
            clock.advance(by: .seconds(3))
        }
        let hostKeys = trust(records, prompt, userWait: userWait)
        let verdict = try await userWait.run(within: .seconds(2)) {
            await hostKeys.verify(DroppingDialer.key(.target), for: TrustFixture.target)
        }
        XCTAssertEqual(verdict, .trusted)
        XCTAssertEqual(userWait.userWaits, 1)
        let book = await TrustFixture.book(records)
        XCTAssertEqual(book?.entries.count, 1, "Trust was saved")
    }

    func testUnreadableKnownHostsAddTheNoteAndAreNeverRewritten() async {
        let (records, backend) = await TrustFixture.records([TrustFixture.storedName: .string("{not json")])
        let prompt = NotedPrompt(.trust)
        let hostKeys = trust(records, prompt)
        let first = await hostKeys.verify(DroppingDialer.key(.target), for: TrustFixture.target)
        XCTAssertEqual(first, .trusted)
        let notes = await prompt.notes
        XCTAssertEqual(notes, [.recordsUnreadable])
        let questions = await prompt.questions
        XCTAssertEqual(questions.map(\.change), [.firstSeen])
        let again = await hostKeys.verify(DroppingDialer.key(.target), for: TrustFixture.target)
        XCTAssertEqual(again, .trusted)
        let asked = await prompt.questions.count
        XCTAssertEqual(asked, 1, "trusted for this run without asking again")
        let raw = await backend.snapshot()[TrustFixture.storedName]
        XCTAssertEqual(raw, .string("{not json"))
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testEachHopOfATwoHopChainAsksSeparately() async {
        let (records, _) = await TrustFixture.records()
        let prompt = NotedPrompt(.trust)
        let log = DialLog(dropAfterVerify: [:])
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock), trust: trust(records, prompt)
        )
        let plan = ConnectionPlan(jumps: [TrustFixture.jump], target: TrustFixture.target, route: .directTCPIP)
        guard case .connected(let connection) = await connect.connect(plan, secrets: TrustFixture.secrets()) else {
            return XCTFail("expected a connection")
        }
        await connection.close()
        let questions = await prompt.questions
        XCTAssertEqual(questions.map(\.hop), [.jump(index: 0), .target])
        XCTAssertEqual(questions.map(\.host), ["jump.example", "target.example"])
        XCTAssertEqual(questions.map(\.port), [22, 2222])
        XCTAssertEqual(questions.map(\.fingerprint), ["SHA256:jump-0-key", "SHA256:target-key"])
        let book = await TrustFixture.book(records)
        XCTAssertEqual(book?.check(host: "jump.example", port: 22, algorithm: "ssh-ed25519", fingerprint: "SHA256:jump-0-key"), .trusted)
        XCTAssertEqual(book?.check(host: "target.example", port: 2222, algorithm: "ssh-ed25519", fingerprint: "SHA256:target-key"), .trusted)
    }

    func testAChangedKeyIsRefusedWithoutAsking() async {
        let stored = KnownHostBook().trusting(host: "target.example", port: 2222, algorithm: "ssh-ed25519",
                                              fingerprint: "SHA256:old-key", trustedAt: clock.wallTime)
        let (records, _) = await TrustFixture.records()
        _ = await records.save(stored)
        let prompt = NotedPrompt(.trust)
        let verdict = await trust(records, prompt).verify(DroppingDialer.key(.target), for: TrustFixture.target)
        XCTAssertEqual(verdict, .rejected(.hostKeyChanged))
        let asked = await prompt.questions.count
        XCTAssertEqual(asked, 0)
        let book = await TrustFixture.book(records)
        XCTAssertEqual(book, stored)
    }

    /// #728 + #733: a host migrated from Dart with its ed25519 key that shows an ECDSA key is asked about (never
    /// refused as changed) and the question names the previously trusted type and fingerprint. Trusting it keeps the
    /// ed25519 entry first.
    func testAMigratedEd25519HostShowingAnECDSAKeyNamesThePreviousType() async {
        let migrated = KnownHostEntry(host: "target.example", port: 2222, keyType: "ssh-ed25519",
                                      fingerprint: "SHA256:ed-key", trustedAt: "2026-11-01T00:00:00.000")
        let (records, _) = await TrustFixture.records()
        _ = await records.save(KnownHostBook([migrated]))
        let prompt = NotedPrompt(.trust)
        let ecdsa = PresentedHostKey(algorithm: "ecdsa-sha2-nistp256", fingerprint: "SHA256:ec-key")
        let verdict = await trust(records, prompt).verify(ecdsa, for: TrustFixture.target)
        XCTAssertEqual(verdict, .trusted)
        let questions = await prompt.questions
        XCTAssertEqual(questions.map(\.algorithm), ["ecdsa-sha2-nistp256"])
        XCTAssertEqual(questions.map(\.change),
                       [.newType(previousAlgorithm: "ssh-ed25519", previousFingerprint: "SHA256:ed-key")])
        let book = await TrustFixture.book(records)
        XCTAssertEqual(book?.entries.map(\.fingerprint), ["SHA256:ed-key", "SHA256:ec-key"])
    }

    /// #733: a host with no stored key is still a plain first seen; there is no previous type to name.
    func testANewHostIsStillAPlainFirstSeen() async {
        let (records, _) = await TrustFixture.records()
        let prompt = NotedPrompt(.trust)
        let verdict = await trust(records, prompt).verify(DroppingDialer.key(.target), for: TrustFixture.target)
        XCTAssertEqual(verdict, .trusted)
        let questions = await prompt.questions
        XCTAssertEqual(questions.map(\.change), [.firstSeen])
    }

    func testAMigratedEd25519HostShowingAnECDSAKeySilentlyNeedsTheUser() async {
        let migrated = KnownHostEntry(host: "target.example", port: 2222, keyType: "ssh-ed25519",
                                      fingerprint: "SHA256:ed-key", trustedAt: "2026-11-01T00:00:00.000")
        let (records, _) = await TrustFixture.records()
        _ = await records.save(KnownHostBook([migrated]))
        let ecdsa = PresentedHostKey(algorithm: "ecdsa-sha2-nistp256", fingerprint: "SHA256:ec-key")
        let verdict = await trust(records, NotedPrompt(.trust), intent: .silent).verify(ecdsa, for: TrustFixture.target)
        XCTAssertEqual(verdict, .needsUser)
    }

    func testTheHopsTrustedKeyTypesAreItsHostKeyPreference() async {
        let migrated = KnownHostEntry(host: "target.example", port: 2222, keyType: "ssh-ed25519",
                                      fingerprint: "SHA256:ed-key", trustedAt: "2026-11-01T00:00:00.000")
        let (records, _) = await TrustFixture.records()
        _ = await records.save(KnownHostBook([migrated]))
        let hostKeys = trust(records, NotedPrompt(.trust))
        let target = await hostKeys.hostKeyAlgorithms(for: TrustFixture.target)
        XCTAssertEqual(target, ["ssh-ed25519"])
        let jump = await hostKeys.hostKeyAlgorithms(for: TrustFixture.jump)
        XCTAssertEqual(jump, [])
    }

    func testATrustedKeyNeverReachesThePrompt() async {
        let stored = KnownHostBook().trusting(host: "target.example", port: 2222, algorithm: "ssh-ed25519",
                                              fingerprint: "SHA256:target-key", trustedAt: clock.wallTime)
        let (records, backend) = await TrustFixture.records()
        _ = await records.save(stored)
        let prompt = NotedPrompt(.reject)
        let verdict = await trust(records, prompt).verify(DroppingDialer.key(.target), for: TrustFixture.target)
        XCTAssertEqual(verdict, .trusted)
        let asked = await prompt.questions.count
        XCTAssertEqual(asked, 0)
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 1)
    }

    func testASilentIntentNeedsTheUserAndNeverPrompts() async {
        let (records, backend) = await TrustFixture.records()
        let prompt = NotedPrompt(.trust)
        let log = DialLog(dropAfterVerify: [:])
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock),
            trust: trust(records, prompt, intent: .silent)
        )
        let outcome = await connect.connect(onlyTarget(), secrets: TrustFixture.secrets())
        guard case .needsUser(let scope) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(scope, .target)
        let asked = await prompt.questions.count
        XCTAssertEqual(asked, 0)
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }

    func testAFailureOnAHopTrustedEarlierIsNotRetried() async {
        let stored = KnownHostBook().trusting(host: "target.example", port: 2222, algorithm: "ssh-ed25519",
                                              fingerprint: "SHA256:target-key", trustedAt: clock.wallTime)
        let (records, _) = await TrustFixture.records()
        _ = await records.save(stored)
        let log = DialLog(dropAfterVerify: [.target: 2])
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock),
            trust: trust(records, NotedPrompt(.trust))
        )
        let outcome = await connect.connect(onlyTarget(), secrets: TrustFixture.secrets())
        guard case .failed(let failure) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(failure.cause, .closed)
        XCTAssertFalse(failure.retried)
        let dials = await log.dials
        XCTAssertEqual(dials, [.target])
    }

    func testARetryThatFailsAgainSaysItWasRetried() async {
        let (records, _) = await TrustFixture.records()
        let log = DialLog(dropAfterVerify: [.target: 2])
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: log), clock: clock),
            trust: trust(records, NotedPrompt(.trust))
        )
        let outcome = await connect.connect(onlyTarget(), secrets: TrustFixture.secrets())
        guard case .failed(let failure) = outcome else { return XCTFail("\(outcome)") }
        XCTAssertEqual(failure, ConnectFailure(hop: .target, stage: .session, cause: .closed, retried: true))
        let dials = await log.dials
        XCTAssertEqual(dials, [.target, .target])
    }
}

final class JumpHostTrustDecisionTests: XCTestCase {
    private let clock = ManualClock()

    private func profile(_ mode: LastHopMode) -> ServerProfile {
        ServerProfile(
            id: "target", name: "Workstation", host: "workstation.example", port: 22, username: "alex",
            jumpChain: [SshJumpHost(id: "hop", name: "Gateway", host: "gateway.example", username: "astra",
                                    identityKeyId: "k", authMethod: .sshKey)],
            lastHopMode: mode
        )
    }

    private func askedHops(_ plan: ConnectionPlan) async -> [HopScope] {
        let (records, _) = await TrustFixture.records()
        let prompt = NotedPrompt(.trust)
        let connect = TrustedChainConnect(
            connector: ChainRunner(dialer: DroppingDialer(log: DialLog(dropAfterVerify: [:])), clock: clock),
            trust: HostKeyTrust(records: records, prompt: prompt, intent: .interactive,
                                userWait: PausingUserWaitClock(clock: clock), clock: clock)
        )
        if case .connected(let connection) = await connect.connect(plan, secrets: TrustFixture.secrets()) {
            await connection.close()
        }
        return await prompt.questions.map(\.hop)
    }

    func testSavedProxyJumpProfilesKeepTheirModeAuthAndAskEveryHostKeyHere() async throws {
        let restored = try JSONDecoder().decode(ServerProfile.self, from: JSONEncoder().encode(profile(.proxyJump)))
        XCTAssertEqual(restored.lastHopMode, .proxyJump)
        let plan = try ConnectionPlan(profile: restored)
        XCTAssertEqual(plan.route, .directTCPIP)
        XCTAssertEqual(plan.target.credential, .password(credentialID: "target"))
        let asked = await askedHops(plan)
        XCTAssertEqual(asked, [.jump(index: 0), .target])
    }

    func testChoosingTheJumpHostsKeysHidesTheTargetCredentialAndItsHostKey() async throws {
        let plan = try ConnectionPlan(profile: profile(.remoteSsh))
        XCTAssertEqual(plan.route, .jumpHostSSH)
        XCTAssertEqual(plan.target.credential, .jumpHostLogin)
        let asked = await askedHops(plan)
        XCTAssertEqual(asked, [.jump(index: 0)], "the jump host's known_hosts decides about the target")
    }
}
