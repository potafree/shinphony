@testable import AppWiring
import Foundation
import OnboardingUI
import ShinAuthTesting
import ShinConnect
import ShinKitTesting
import ShinModels
import ShinPairing
import ShinStore
import XCTest

/// NR-99: the pairing service behind the NR-62 pages (begin → review → confirm / save for later / leave) and the
/// paired-computer store (profile, key record, journal, pins). Ports the NR-62 cases moved here.
final class PairingServiceTests: XCTestCase {
    private let key = "se-p256:0123abcd-0000-4000-8000-00000000beef"
    private let hello = PairingHello(
        pairingId: "inv1", name: "Studio", address: "studio.example", port: 22, username: "STUDIO\\me",
        pins: ["SHA256:pinA", "SHA256:pinB"], helperHash: String(repeating: "a", count: 64))

    private func make(
        session: FakePairingSession? = nil, prover: FakeProver = FakeProver()
    ) async -> (AppPairingService, FakePairingSession, FakeProver, PairedComputerStore, DefaultsStore) {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let store = PairedComputerStore(defaults: defaults, receipt: receipt, keychain: KeychainStore(backend: InMemoryKeychainBackend()))
        let session = session ?? FakePairingSession(hello: hello, grant: PairingKeyGrant(keyId: key, publicKey: "ecdsa-sha2-nistp256 AAAA"))
        let service = AppPairingService(session: session, prover: prover, store: store)
        return (service, session, prover, store, defaults)
    }

    private func invitation() -> SshPairInvitation {
        SshPairInvitation.command(nowMilliseconds: Int64(Date().timeIntervalSince1970 * 1000))
    }

    private func review(name: String = "Studio", user: String = "me", address: String = "studio.example", port: Int = 22)
        -> PairingReviewValues {
        PairingReviewValues(name: name, username: user, address: address, port: port)
    }

    func testOlderHookComputerUserIsSavedAsThePlainUser() async throws {
        let (service, _, prover, store, _) = await make()
        let candidate = try await service.begin(invitation())
        XCTAssertEqual(candidate.username, "me")
        XCTAssertEqual(candidate.pins, ["SHA256:pinA", "SHA256:pinB"])
        _ = try await service.confirm(candidate, review: review(user: candidate.username))
        let saved = await store.servers()
        XCTAssertEqual(saved.map(\.username), ["me"])
        XCTAssertEqual(prover.proved.map(\.username), ["me"])
    }

    func testReviewOverridesChangeTheProfileJournalAndProofTargetButNotThePins() async throws {
        let (service, _, prover, store, _) = await make()
        let candidate = try await service.begin(invitation())
        let connected = try await service.confirm(
            candidate, review: review(name: "Lab box", user: "alice", address: "192.0.2.7", port: 2222))
        XCTAssertEqual(connected, ConnectedComputer(id: "ssh-pair-inv1", name: "Lab box", username: "alice",
                                                    address: "192.0.2.7", port: 2222))
        XCTAssertEqual(prover.proved.map { "\($0.host):\($0.port)" }, ["192.0.2.7:2222"])
        XCTAssertEqual(prover.pins, [["SHA256:pinA", "SHA256:pinB"]])
        let all = await store.servers()
        let profile = try XCTUnwrap(all.first)
        XCTAssertEqual(profile.id, "ssh-pair-inv1")
        XCTAssertEqual(profile.authMethod, .sshKey)
        XCTAssertEqual(profile.identityKeyId, key)
        let record = try await store.journal.read("ssh-pair-inv1")
        XCTAssertEqual(record?["target"], .string(#"["192.0.2.7",2222,"alice"]"#))
        XCTAssertEqual(record?["phase"], .string("complete"))
        XCTAssertNil(record?["pins"])
        let pins = await store.hostPins(serverID: "ssh-pair-inv1")
        XCTAssertNil(pins)
    }

    func testTheReviewedUserIsSavedAndAnEditedPendingProfileConnectsAsEdited() async throws {
        let prover = FakeProver(failure: .unreachable("Could not reach this computer."))
        let (service, _, _, store, _) = await make(prover: prover)
        let candidate = try await service.begin(invitation())
        do {
            _ = try await service.confirm(candidate, review: review(user: "bob"))
            XCTFail("expected a reachability failure")
        } catch let failure as PairingServiceFailure {
            XCTAssertEqual(failure, .reachability("Could not reach this computer."))
        }
        _ = try await service.saveForLater(candidate, review: review(user: "bob"))
        let all = await store.servers()
        var edited = try XCTUnwrap(all.first)
        XCTAssertEqual(edited.username, "bob")
        edited.username = "carol"
        try await store.completeAfterConnect(edited)
        let record = try await store.journal.read(edited.id)
        XCTAssertEqual(record?["target"], .string(#"["studio.example",22,"carol"]"#))
        XCTAssertEqual(record?["phase"], .string("complete"))
    }

    func testAnEmptyReviewedUserIsRefusedBeforeAnythingIsSaved() async throws {
        let (service, session, prover, store, _) = await make()
        let candidate = try await service.begin(invitation())
        await XCTAssertThrowsAsync(try await service.confirm(candidate, review: review(user: "  ")))
        XCTAssertEqual(session.authorizeCount, 0)
        XCTAssertEqual(prover.proved.count, 0)
        let saved = await store.servers()
        XCTAssertEqual(saved, [])
    }

    func testInvalidReviewValuesAreRejectedBeforeAnyProofConnection() async throws {
        let (service, session, prover, _, _) = await make()
        let candidate = try await service.begin(invitation())
        for bad in [review(name: ""), review(address: "studio example"), review(address: "me@studio"), review(port: 0)] {
            await XCTAssertThrowsAsync(try await service.confirm(candidate, review: bad))
        }
        XCTAssertEqual(session.authorizeCount, 0)
        XCTAssertEqual(prover.proved.count, 0)
    }

    func testComputerReviewRequiresExactPublicKeyConsentAndCancellationIsNeutral() async throws {
        let session = FakePairingSession(hello: hello, grant: nil)
        let (service, _, prover, store, _) = await make(session: session)
        let candidate = try await service.begin(invitation())
        do {
            _ = try await service.confirm(candidate, review: review())
            XCTFail("expected cancellation")
        } catch let failure as PairingServiceFailure {
            XCTAssertEqual(failure, .failure(AppPairingService.approvalCancelled))
        }
        XCTAssertEqual(prover.proved.count, 0)
        let saved = await store.servers()
        XCTAssertEqual(saved, [])
        XCTAssertEqual(session.completed, 0)
    }

    func testSavingForLaterPinsTheHelloKeyAndTheFirstConnectCompletesIt() async throws {
        let (service, session, _, store, _) = await make(prover: FakeProver(failure: .unreachable("x")))
        let candidate = try await service.begin(invitation())
        _ = try? await service.confirm(candidate, review: review())
        let later = try await service.saveForLater(candidate, review: review())
        XCTAssertEqual(later.id, "ssh-pair-inv1")
        XCTAssertEqual(session.completed, 1)
        let pinned = await store.hostPins(serverID: later.id)
        XCTAssertEqual(pinned, ["SHA256:pinA", "SHA256:pinB"])
        let pendingIDs = await store.pendingVerification()
        XCTAssertEqual(pendingIDs, [later.id])
        let all = await store.servers()
        try await store.completeAfterConnect(try XCTUnwrap(all.first))
        let after = await store.hostPins(serverID: later.id)
        XCTAssertNil(after)
    }

    func testARestartRestoresThePinsForAProfileSavedForLater() async throws {
        let (service, _, _, _, defaults) = await make(prover: FakeProver(failure: .unreachable("x")))
        let candidate = try await service.begin(invitation())
        _ = try? await service.confirm(candidate, review: review())
        _ = try await service.saveForLater(candidate, review: review())
        let receipt = await defaults.migrationRead().receipt
        let restarted = PairedComputerStore(defaults: defaults, receipt: receipt, keychain: KeychainStore(backend: InMemoryKeychainBackend()))
        let pins = await restarted.hostPins(serverID: "ssh-pair-inv1")
        XCTAssertEqual(pins, ["SHA256:pinA", "SHA256:pinB"])
        let catalog = StoredServerCatalog(store: defaults, pins: restarted)
        let viaCatalog = await catalog.hostPins(serverID: "ssh-pair-inv1")
        XCTAssertEqual(viaCatalog, pins)
    }

    func testAChangedHostKeyFailsClosedForAProfileSavedForLater() async throws {
        let (service, _, _, store, _) = await make(prover: FakeProver(failure: .unreachable("x")))
        let candidate = try await service.begin(invitation())
        _ = try? await service.confirm(candidate, review: review())
        _ = try await service.saveForLater(candidate, review: review())
        // The pins go into every EnsureTarget for this computer; the pool rejects any other target host key.
        let read = await store.hostPins(serverID: "ssh-pair-inv1")
        let pins = try XCTUnwrap(read)
        XCTAssertFalse(PairedComputerStore.accepts(fingerprint: "SHA256:changed", pins: pins))
        XCTAssertTrue(PairedComputerStore.accepts(fingerprint: "SHA256:pinA", pins: pins))
        XCTAssertFalse(PairedComputerStore.accepts(fingerprint: "SHA256:pinA", pins: []))
    }

    func testAProfilePairedBeforeTheFixLoadsWithThePlainUserAndItsKeyRecordMoves() async throws {
        let (_, _, _, store, _) = await make()
        let old = ServerProfile(id: "ssh-pair-old", name: "Studio", host: "studio.example", port: 22,
                                username: "STUDIO\\me", authMethod: .sshKey, identityKeyId: key)
        try await store.book.save(old, password: nil, jumpPasswords: [:])
        try await store.journal.write("ssh-pair-old", [
            "schema": .int(1), "target": .string(#"["studio.example",22,"STUDIO\\me"]"#), "keyId": .string(key),
            "phase": .string("complete"),
        ])
        let loaded = await store.migratePairedUsers()
        XCTAssertEqual(loaded.map(\.username), ["me"])
        let record = try await store.journal.read("ssh-pair-old")
        XCTAssertEqual(record?["target"], .string(#"["studio.example",22,"me"]"#))
    }

    func testLeavingAfterTheKeyIsInstalledKeepsTheComputer() async throws {
        let (service, _, _, store, _) = await make(prover: FakeProver(failure: .unreachable("x")))
        let candidate = try await service.begin(invitation())
        _ = try? await service.confirm(candidate, review: review(user: "bob"))
        let kept = await service.leave()
        XCTAssertEqual(kept?.id, "ssh-pair-inv1")
        let saved = await store.servers()
        XCTAssertEqual(saved.map(\.username), ["bob"])
        let pins = await store.hostPins(serverID: "ssh-pair-inv1")
        XCTAssertEqual(pins, ["SHA256:pinA", "SHA256:pinB"])
    }

    /// Dart "auto-verify runs once and offers notifications for this computer": one confirm authorizes once,
    /// proves once and returns the saved computer, whose id the notification hand-off uses.
    func testAutoVerifyRunsOnceAndTheConnectedComputerIsTheNotificationTarget() async throws {
        let (service, session, prover, store, _) = await make()
        let candidate = try await service.begin(invitation())
        let connected = try await service.confirm(candidate, review: review())
        XCTAssertEqual(session.authorizeCount, 1)
        XCTAssertEqual(prover.proved.count, 1)
        XCTAssertEqual(session.completed, 1)
        XCTAssertEqual(connected.id, "ssh-pair-inv1")
        let saved = await store.servers()
        XCTAssertEqual(saved.map(\.id), [connected.id])
    }

    func testLeavingBeforeTheKeyIsInstalledKeepsNothing() async throws {
        let (service, _, _, store, _) = await make()
        _ = try await service.begin(invitation())
        let kept = await service.leave()
        XCTAssertNil(kept)
        let saved = await store.servers()
        XCTAssertEqual(saved, [])
    }

    func testPairedKeyIsListedAsADeviceKeyOnce() async throws {
        let (service, _, _, store, _) = await make()
        let candidate = try await service.begin(invitation())
        _ = try await service.confirm(candidate, review: review())
        let keys = await store.book.keys()
        XCTAssertEqual(keys.map(\.id), [key])
        XCTAssertEqual(keys.first?.name, "Studio · This device")
    }

    func testConfirmDeliversSasCodeBeforeWaitForReceipt() async throws {
        let order = OrderRecorder()
        let session = OrderingPairingSession(
            hello: hello,
            grant: PairingKeyGrant(keyId: key, publicKey: "ecdsa-sha2-nistp256 AAAA", sasCode: "749286"),
            order: order)
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let store = PairedComputerStore(defaults: defaults, receipt: receipt,
                                        keychain: KeychainStore(backend: InMemoryKeychainBackend()))
        let service = AppPairingService(session: session, prover: FakeProver(), store: store)
        let candidate = try await service.begin(invitation())
        _ = try await service.confirm(candidate, review: review()) { sas in
            await order.record("sas:\(sas)")
        }
        let events = await order.events
        XCTAssertEqual(events, ["authorize", "sas:749286", "waitForReceipt"])
    }

    func testConfirmRedeliversSasCodeOnRetryWhenGrantExistsAndNotInstalled() async throws {
        let order = OrderRecorder()
        let session = OrderingPairingSession(
            hello: hello,
            grant: PairingKeyGrant(keyId: key, publicKey: "ecdsa-sha2-nistp256 AAAA", sasCode: "233861"),
            order: order,
            failFirstReceipt: true)
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let store = PairedComputerStore(defaults: defaults, receipt: receipt,
                                        keychain: KeychainStore(backend: InMemoryKeychainBackend()))
        let service = AppPairingService(session: session, prover: FakeProver(), store: store)
        let candidate = try await service.begin(invitation())
        do {
            _ = try await service.confirm(candidate, review: review()) { sas in
                await order.record("sas1:\(sas)")
            }
            XCTFail("expected first waitForReceipt to fail")
        } catch {}
        _ = try await service.confirm(candidate, review: review()) { sas in
            await order.record("sas2:\(sas)")
        }
        let events = await order.events
        XCTAssertEqual(events, [
            "authorize",
            "sas1:233861",
            "waitForReceipt",
            "sas2:233861",
            "waitForReceipt",
        ])
    }

    func testConfirmSkipsSasDeliveryWhenAlreadyInstalledOnProofRetry() async throws {
        let order = OrderRecorder()
        let session = OrderingPairingSession(
            hello: hello,
            grant: PairingKeyGrant(keyId: key, publicKey: "ecdsa-sha2-nistp256 AAAA", sasCode: "749286"),
            order: order)
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        let store = PairedComputerStore(defaults: defaults, receipt: receipt,
                                        keychain: KeychainStore(backend: InMemoryKeychainBackend()))
        let service = AppPairingService(session: session, prover: FakeProver(failure: .unreachable("offline")), store: store)
        let candidate = try await service.begin(invitation())
        _ = try? await service.confirm(candidate, review: review()) { sas in
            await order.record("sas1:\(sas)")
        }
        _ = try? await service.confirm(candidate, review: review()) { sas in
            await order.record("sas2:\(sas)")
        }
        let events = await order.events
        XCTAssertEqual(events, ["authorize", "sas1:749286", "waitForReceipt"])
    }
}

// MARK: - Fakes

final class FakePairingSession: PairingSession, @unchecked Sendable {
    private let lock = NSLock()
    private let hello: PairingHello
    private let grant: PairingKeyGrant?
    private var authorized = 0
    private var done = 0
    var authorizeCount: Int { lock.withLock { authorized } }
    var completed: Int { lock.withLock { done } }

    init(hello: PairingHello, grant: PairingKeyGrant?) {
        self.hello = hello
        self.grant = grant
    }

    func begin(_ invitation: SshPairInvitation) async throws {}
    func waitForHello() async throws -> PairingHello { hello }
    func authorize(_ hello: PairingHello) async throws -> PairingKeyGrant {
        lock.withLock { authorized += 1 }
        guard let grant else { throw PairingError.reviewCancelled }
        return grant
    }
    func waitForReceipt() async throws {}
    func complete() async { lock.withLock { done += 1 } }
}

final class FakeProver: PairingLoginProving, @unchecked Sendable {
    private let lock = NSLock()
    private let failure: PairingProofFailure?
    private var calls: [(ServerProfile, Set<String>)] = []
    var proved: [ServerProfile] { lock.withLock { calls.map(\.0) } }
    var pins: [Set<String>] { lock.withLock { calls.map(\.1) } }

    init(failure: PairingProofFailure? = nil) { self.failure = failure }

    func prove(_ profile: ServerProfile, pins: Set<String>) async throws {
        lock.withLock { calls.append((profile, pins)) }
        if let failure { throw failure }
    }
}

func XCTAssertThrowsAsync<T>(_ body: @autoclosure () async throws -> T, file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await body()
        XCTFail("expected an error", file: file, line: line)
    } catch {}
}

final class PairingRelayTests: XCTestCase {
    func testReachabilityFailuresOfferSaveLaterAndTrustFailuresDoNot() {
        for cause: ConnectCause in [.dns, .refused, .unreachable, .timeout, .reset, .closed] {
            guard case .unreachable = PairingProofClassifier.failure(cause, isJump: false) else {
                return XCTFail("\(cause) should be reachability")
            }
        }
        for cause: ConnectCause in [.hostKeyChanged, .hostKeyUntrusted, .hostKeySignature, .authRejected, .unlockCancelled] {
            guard case .refused = PairingProofClassifier.failure(cause, isJump: false) else {
                return XCTFail("\(cause) must not offer save later")
            }
        }
        XCTAssertEqual(PairingProofClassifier.failure(.timeout, isJump: true), .unreachable("The jump host connection failed."))
    }

    func testTheRelayRequestCarriesTheCapabilityNeverTheSecret() throws {
        let request = try HTTPPairingTransport.request(path: "/phone", auth: "cap", body: ["id": .string("inv1")])
        XCTAssertEqual(request.url?.absoluteString, "https://notify.potafree.net/production/v1/ssh-pair/phone")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer cap")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(String(data: request.httpBody ?? Data(), encoding: .utf8), #"{"id":"inv1"}"#)
    }

    func testRelayRequestDisablesHTTP3() throws {
        let request = try HTTPPairingTransport.request(path: "/phone", auth: "cap", body: ["id": .string("inv1")])
        XCTAssertFalse(request.assumesHTTP3Capable)
    }

    func testHTTPPairingTransportResetsSessionOnURLErrorAndRethrows() async {
        let resets = CallCounter()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubPairingURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { StubPairingURLProtocol.reset() }

        StubPairingURLProtocol.setHandler { _ in
            throw URLError(.timedOut)
        }
        let transport = HTTPPairingTransport(session: session) {
            await resets.increment()
        }
        do {
            _ = try await transport.post("/phone", auth: "cap", body: ["id": .string("inv1")])
            XCTFail("expected URLError.timedOut")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        } catch {
            XCTFail("expected URLError, got \(error)")
        }
        let resetCountAfterTimeout = await resets.value
        XCTAssertEqual(resetCountAfterTimeout, 1)

        StubPairingURLProtocol.setHandler { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 502, httpVersion: nil, headerFields: nil)!
            return (response, Data("bad gateway".utf8))
        }
        do {
            _ = try await transport.post("/phone", auth: "cap", body: ["id": .string("inv1")])
            XCTFail("expected PairingError.invalidResponse")
        } catch let error as PairingError {
            XCTAssertEqual(error, .invalidResponse)
        } catch {
            XCTFail("expected PairingError.invalidResponse, got \(error)")
        }
        let resetCountAfter502 = await resets.value
        XCTAssertEqual(resetCountAfter502, 1)
    }

    func testHTTPPairingTransportDoesNotResetSessionOnCancelledURLError() async {
        let resets = CallCounter()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubPairingURLProtocol.self]
        let session = URLSession(configuration: config)
        defer { StubPairingURLProtocol.reset() }

        let transport = HTTPPairingTransport(session: session) {
            await resets.increment()
        }
        StubPairingURLProtocol.setHandler { _ in
            throw URLError(.cancelled)
        }
        do {
            _ = try await transport.post("/phone", auth: "cap", body: ["id": .string("inv1")])
            XCTFail("expected URLError.cancelled")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        } catch {
            XCTFail("expected URLError.cancelled, got \(error)")
        }
        let resetAfterCancelled = await resets.value
        XCTAssertEqual(resetAfterCancelled, 0)

        StubPairingURLProtocol.setHandler { _ in
            throw NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        }
        do {
            _ = try await transport.post("/phone", auth: "cap", body: ["id": .string("inv1")])
            XCTFail("expected NSURLErrorCancelled")
        } catch let error as NSError {
            XCTAssertEqual(error.domain, NSURLErrorDomain)
            XCTAssertEqual(error.code, NSURLErrorCancelled)
        }
        let resetAfterBridgedCancelled = await resets.value
        XCTAssertEqual(resetAfterBridgedCancelled, 0)
    }

    func testRelayPairingSessionRetriesWaitForHelloOnTransientURLErrors() async throws {
        let ctx = try await makeScriptedRelaySession(mode: .qr)
        let helloReply: [String: JSONValue] = [
            "schema": .int(1),
            "id": .string(ctx.invitation.id),
            "mode": .string(ctx.invitation.mode.rawValue),
            "expires": .int(Int(ctx.invitation.expires)),
            "hello": .object(ctx.helloMessage.json),
        ]
        await ctx.transport.enqueue([
            .failure(URLError(.timedOut)),
            .failure(URLError(.networkConnectionLost)),
            .failure(NSError(domain: NSURLErrorDomain, code: NSURLErrorCannotConnectToHost)),
            .success(helloReply),
        ])
        try await ctx.session.begin(ctx.invitation)
        let hello = try await ctx.session.waitForHello()
        XCTAssertEqual(hello.pairingId, ctx.invitation.id)
        let polls = await ctx.transport.pollCount
        XCTAssertEqual(polls, 4)
    }

    func testRelayPairingSessionRetriesWaitForReceiptOnTransientURLErrors() async throws {
        let ctx = try await makeScriptedRelaySession(mode: .qr)
        let helloReply: [String: JSONValue] = [
            "schema": .int(1),
            "id": .string(ctx.invitation.id),
            "mode": .string(ctx.invitation.mode.rawValue),
            "expires": .int(Int(ctx.invitation.expires)),
            "hello": .object(ctx.helloMessage.json),
        ]
        await ctx.transport.enqueue([.success(helloReply)])
        try await ctx.session.begin(ctx.invitation)
        let hello = try await ctx.session.waitForHello()
        _ = try await ctx.session.authorize(hello)
        let rawKeyMessage = await ctx.client.keyMessage
        let keyMessage = try XCTUnwrap(rawKeyMessage)
        let rawKeyId = await ctx.client.keyId
        let keyId = try XCTUnwrap(rawKeyId)
        let receipt = try ctx.invitation.seal("receipt", [
            .string(keyId.rawValue),
            .string(PairEncoding.hash(keyMessage.payload)),
            .string("installed"),
        ])
        let receiptReply: [String: JSONValue] = [
            "schema": .int(1),
            "id": .string(ctx.invitation.id),
            "mode": .string(ctx.invitation.mode.rawValue),
            "expires": .int(Int(ctx.invitation.expires)),
            "receipt": .object(receipt.json),
        ]
        await ctx.transport.resetPollCount()
        await ctx.transport.enqueue([
            .failure(URLError(.timedOut)),
            .failure(URLError(.networkConnectionLost)),
            .success(receiptReply),
        ])
        try await ctx.session.waitForReceipt()
        let polls = await ctx.transport.pollCount
        XCTAssertEqual(polls, 3)
    }

    func testRelayPairingSessionThrowsExpiredWhenTransientErrorHappensAfterExpiry() async throws {
        let helloCtx = try await makeScriptedRelaySession(mode: .qr)
        let clock = helloCtx.clock
        await helloCtx.transport.enqueue([.failure(URLError(.timedOut))])
        await helloCtx.transport.setOnPoll {
            clock.advance(by: .seconds(61))
        }
        try await helloCtx.session.begin(helloCtx.invitation)
        do {
            _ = try await helloCtx.session.waitForHello()
            XCTFail("expected PairingError.expired")
        } catch let error as PairingError {
            XCTAssertEqual(error, .expired)
        }
        let helloPolls = await helloCtx.transport.pollCount
        XCTAssertEqual(helloPolls, 1)
        let helloInvitation = await helloCtx.client.invitation
        XCTAssertNil(helloInvitation)

        let receiptCtx = try await makeScriptedRelaySession(mode: .qr)
        let helloReply: [String: JSONValue] = [
            "schema": .int(1),
            "id": .string(receiptCtx.invitation.id),
            "mode": .string(receiptCtx.invitation.mode.rawValue),
            "expires": .int(Int(receiptCtx.invitation.expires)),
            "hello": .object(receiptCtx.helloMessage.json),
        ]
        await receiptCtx.transport.enqueue([.success(helloReply)])
        try await receiptCtx.session.begin(receiptCtx.invitation)
        let hello = try await receiptCtx.session.waitForHello()
        _ = try await receiptCtx.session.authorize(hello)
        await receiptCtx.transport.resetPollCount()
        await receiptCtx.transport.enqueue([.failure(URLError(.timedOut))])
        await receiptCtx.transport.setOnPoll {
            receiptCtx.clock.advance(by: .seconds(61))
        }
        do {
            try await receiptCtx.session.waitForReceipt()
            XCTFail("expected PairingError.expired")
        } catch let error as PairingError {
            XCTAssertEqual(error, .expired)
        }
        let receiptPolls = await receiptCtx.transport.pollCount
        XCTAssertEqual(receiptPolls, 1)
        let receiptInvitation = await receiptCtx.client.invitation
        XCTAssertNil(receiptInvitation)
    }

    func testRelayPairingSessionDoesNotRetryCancelledOrPairingErrors() async throws {
        let nonRetryable: [any Error] = [
            URLError(.cancelled),
            NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled),
            CancellationError(),
            PairingError.authenticationFailed,
            PairingError.receiptMismatch,
        ]
        for expected in nonRetryable {
            let ctx = try await makeScriptedRelaySession(mode: .qr)
            await ctx.transport.enqueue([.failure(expected)])
            try await ctx.session.begin(ctx.invitation)
            do {
                _ = try await ctx.session.waitForHello()
                XCTFail("expected error \(expected) in waitForHello")
            } catch {}
            let polls = await ctx.transport.pollCount
            XCTAssertEqual(polls, 1, "waitForHello retried \(expected)")

            let rctx = try await makeScriptedRelaySession(mode: .qr)
            let helloReply: [String: JSONValue] = [
                "schema": .int(1),
                "id": .string(rctx.invitation.id),
                "mode": .string(rctx.invitation.mode.rawValue),
                "expires": .int(Int(rctx.invitation.expires)),
                "hello": .object(rctx.helloMessage.json),
            ]
            await rctx.transport.enqueue([.success(helloReply)])
            try await rctx.session.begin(rctx.invitation)
            let hello = try await rctx.session.waitForHello()
            _ = try await rctx.session.authorize(hello)
            await rctx.transport.resetPollCount()
            await rctx.transport.enqueue([.failure(expected)])
            do {
                try await rctx.session.waitForReceipt()
                XCTFail("expected error \(expected) in waitForReceipt")
            } catch {}
            let rpolls = await rctx.transport.pollCount
            XCTAssertEqual(rpolls, 1, "waitForReceipt retried \(expected)")
        }

        let mismatchCtx = try await makeScriptedRelaySession(mode: .qr)
        let helloReply: [String: JSONValue] = [
            "schema": .int(1),
            "id": .string(mismatchCtx.invitation.id),
            "mode": .string(mismatchCtx.invitation.mode.rawValue),
            "expires": .int(Int(mismatchCtx.invitation.expires)),
            "hello": .object(mismatchCtx.helloMessage.json),
        ]
        await mismatchCtx.transport.enqueue([.success(helloReply)])
        try await mismatchCtx.session.begin(mismatchCtx.invitation)
        let hello = try await mismatchCtx.session.waitForHello()
        _ = try await mismatchCtx.session.authorize(hello)
        let badReceipt = try mismatchCtx.invitation.seal("receipt", [
            .string("se-p256:00000000-0000-4000-8000-000000000000"),
            .string("wrong-hash"),
            .string("installed"),
        ])
        await mismatchCtx.transport.resetPollCount()
        await mismatchCtx.transport.enqueue([[
            "schema": .int(1),
            "id": .string(mismatchCtx.invitation.id),
            "mode": .string(mismatchCtx.invitation.mode.rawValue),
            "expires": .int(Int(mismatchCtx.invitation.expires)),
            "receipt": .object(badReceipt.json),
        ]].map(Result.success))
        do {
            try await mismatchCtx.session.waitForReceipt()
            XCTFail("expected PairingError.receiptMismatch")
        } catch let error as PairingError {
            XCTAssertEqual(error, .receiptMismatch)
        }
        let mismatchPolls = await mismatchCtx.transport.pollCount
        XCTAssertEqual(mismatchPolls, 1)
    }

    func testRelayPairingSessionComputesSasCodeForQRModeAndNilForCommandMode() async throws {
        let qr = try await makeRelaySession(mode: .qr)
        try await qr.session.begin(qr.invitation)
        let qrHello = try await qr.session.waitForHello()
        let qrGrant = try await qr.session.authorize(qrHello)
        let rawQrKeyMessage = await qr.client.keyMessage
        let qrKeyMessage = try XCTUnwrap(rawQrKeyMessage)
        let expectedSas = qr.invitation.sas(hello: qr.helloMessage, key: qrKeyMessage)
        XCTAssertEqual(qrGrant.sasCode, expectedSas)
        XCTAssertEqual(qrGrant.sasCode?.count, 6)

        let cmd = try await makeRelaySession(mode: .command)
        try await cmd.session.begin(cmd.invitation)
        let cmdHello = try await cmd.session.waitForHello()
        let cmdGrant = try await cmd.session.authorize(cmdHello)
        XCTAssertNil(cmdGrant.sasCode)
    }

    private func makeRelaySession(mode: SshPairInvitation.Mode) async throws -> (
        session: RelayPairingSession, client: SshPairingClient, invitation: SshPairInvitation, helloMessage: PairMessage
    ) {
        let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))
        let nowMs = Int64(clock.wallTime.timeIntervalSince1970 * 1000)
        let expires = nowMs + 60_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + (mode == .qr ? 1 : 31)) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + (mode == .qr ? 2 : 32)) })
        let fingerprint = "SHA256:" + Data(repeating: 1, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let helperHash = String(repeating: "b", count: 64)
        let helloValues: [JSONValue] = [
            .string("Studio"), .string("studio.local"), .int(22), .string("me"),
            .array([.string(fingerprint)]), .string(helperHash), .string(mode.rawValue),
            .int(Int(expires)),
        ]
        let commandInv = try SshPairInvitation.parse(
            JSONValue.object([
                "v": .int(1), "id": .string(rawID), "secret": .string(rawSecret),
                "expires": .int(Int(expires)), "mode": .string("command"),
            ]).jsonString(),
            nowMilliseconds: nowMs)
        let helloMessage = try commandInv.seal("hello", helloValues)
        let invitation: SshPairInvitation
        if mode == .qr {
            let helloHash = PairEncoding.hash(helloMessage.payload)
            invitation = try SshPairInvitation.parse(
                JSONValue.object([
                    "v": .int(1), "id": .string(rawID), "secret": .string(rawSecret),
                    "expires": .int(Int(expires)), "mode": .string("qr"),
                    "helloHash": .string(helloHash),
                ]).jsonString(),
                nowMilliseconds: nowMs)
        } else {
            invitation = commandInv
        }
        let transport = RelayStubTransport(invitation: invitation, hello: helloMessage)
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let client = SshPairingClient(transport: transport, keychain: keychain, deviceKeys: FakeDeviceKeyStore(), clock: clock)
        let session = RelayPairingSession(client: client, interval: .milliseconds(1), review: { _ in true })
        return (session, client, invitation, helloMessage)
    }

    private func makeScriptedRelaySession(mode: SshPairInvitation.Mode) async throws -> (
        session: RelayPairingSession, client: SshPairingClient, invitation: SshPairInvitation,
        helloMessage: PairMessage, transport: ScriptedRelayTransport, clock: ManualClock
    ) {
        let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))
        let nowMs = Int64(clock.wallTime.timeIntervalSince1970 * 1000)
        let expires = nowMs + 60_000
        let rawID = PairEncoding.base64((0..<16).map { UInt8($0 + 1) })
        let rawSecret = PairEncoding.base64((0..<32).map { UInt8($0 + 2) })
        let fingerprint = "SHA256:" + Data(repeating: 1, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let helperHash = String(repeating: "b", count: 64)
        let helloValues: [JSONValue] = [
            .string("Studio"), .string("studio.local"), .int(22), .string("me"),
            .array([.string(fingerprint)]), .string(helperHash), .string(mode.rawValue),
            .int(Int(expires)),
        ]
        let commandInv = try SshPairInvitation.parse(
            JSONValue.object([
                "v": .int(1), "id": .string(rawID), "secret": .string(rawSecret),
                "expires": .int(Int(expires)), "mode": .string("command"),
            ]).jsonString(),
            nowMilliseconds: nowMs)
        let helloMessage = try commandInv.seal("hello", helloValues)
        let invitation: SshPairInvitation
        if mode == .qr {
            let helloHash = PairEncoding.hash(helloMessage.payload)
            invitation = try SshPairInvitation.parse(
                JSONValue.object([
                    "v": .int(1), "id": .string(rawID), "secret": .string(rawSecret),
                    "expires": .int(Int(expires)), "mode": .string("qr"),
                    "helloHash": .string(helloHash),
                ]).jsonString(),
                nowMilliseconds: nowMs)
        } else {
            invitation = commandInv
        }
        let transport = ScriptedRelayTransport(invitation: invitation)
        let keychain = KeychainStore(backend: InMemoryKeychainBackend())
        let client = SshPairingClient(transport: transport, keychain: keychain, deviceKeys: FakeDeviceKeyStore(), clock: clock)
        let session = RelayPairingSession(client: client, interval: .milliseconds(1), review: { _ in true })
        return (session, client, invitation, helloMessage, transport, clock)
    }
}

private actor CallCounter {
    private(set) var value = 0
    func increment() { value += 1 }
}

private final class StubPairingURLProtocol: URLProtocol, @unchecked Sendable {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    static func setHandler(_ block: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
        lock.withLock { handler = block }
    }

    static func reset() {
        setHandler(nil)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let block = Self.lock.withLock { Self.handler }
        guard let block else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try block(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

private actor ScriptedRelayTransport: PairingTransport {
    let invitation: SshPairInvitation
    private var queue: [Result<[String: JSONValue], any Error>] = []
    private var onPoll: (@Sendable () -> Void)?
    private(set) var pollCount = 0

    init(invitation: SshPairInvitation) {
        self.invitation = invitation
    }

    func enqueue(_ items: [Result<[String: JSONValue], any Error>]) {
        queue.append(contentsOf: items)
    }

    func setOnPoll(_ block: (@Sendable () -> Void)?) {
        onPoll = block
    }

    func resetPollCount() {
        pollCount = 0
    }

    func post(_ path: String, auth: String?, body: [String: JSONValue]) async throws -> [String: JSONValue] {
        if body["kind"] != nil {
            return [
                "schema": .int(1),
                "id": .string(invitation.id),
                "mode": .string(invitation.mode.rawValue),
                "expires": .int(Int(invitation.expires)),
            ]
        }
        pollCount += 1
        onPoll?()
        guard !queue.isEmpty else {
            return [
                "schema": .int(1),
                "id": .string(invitation.id),
                "mode": .string(invitation.mode.rawValue),
                "expires": .int(Int(invitation.expires)),
            ]
        }
        return try queue.removeFirst().get()
    }
}

private actor OrderRecorder {
    private(set) var events: [String] = []
    func record(_ event: String) { events.append(event) }
}

private final class OrderingPairingSession: PairingSession, @unchecked Sendable {
    private let hello: PairingHello
    private let grant: PairingKeyGrant
    private let order: OrderRecorder
    private var shouldFailFirstReceipt: Bool

    init(hello: PairingHello, grant: PairingKeyGrant, order: OrderRecorder, failFirstReceipt: Bool = false) {
        self.hello = hello
        self.grant = grant
        self.order = order
        self.shouldFailFirstReceipt = failFirstReceipt
    }

    func begin(_ invitation: SshPairInvitation) async throws {}
    func waitForHello() async throws -> PairingHello { hello }
    func authorize(_ hello: PairingHello) async throws -> PairingKeyGrant {
        await order.record("authorize")
        return grant
    }
    func waitForReceipt() async throws {
        await order.record("waitForReceipt")
        if shouldFailFirstReceipt {
            shouldFailFirstReceipt = false
            throw PairingServiceFailure.failure("receipt timeout")
        }
    }
    func complete() async {}
}

private actor RelayStubTransport: PairingTransport {
    let invitation: SshPairInvitation
    let hello: PairMessage

    init(invitation: SshPairInvitation, hello: PairMessage) {
        self.invitation = invitation
        self.hello = hello
    }

    func post(_ path: String, auth: String?, body: [String: JSONValue]) async throws -> [String: JSONValue] {
        var reply: [String: JSONValue] = [
            "schema": .int(1),
            "id": .string(invitation.id),
            "mode": .string(invitation.mode.rawValue),
            "expires": .int(Int(invitation.expires)),
        ]
        if body["kind"] == nil {
            reply["hello"] = .object(hello.json)
        }
        return reply
    }
}
