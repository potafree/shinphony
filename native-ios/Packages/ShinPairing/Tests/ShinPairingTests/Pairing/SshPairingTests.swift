import Foundation
import ShinAuth
import ShinAuthTesting
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

final class SshPairingTests: XCTestCase {
    var vector: [String: JSONValue] = [:]
    var rawInvitation: [String: JSONValue] = [:]
    var now: Int64 = 0
    var invitation: SshPairInvitation!

    override func setUpWithError() throws {
        vector = try Fixtures.object("fixtures/ssh-pair-v1.json")
        rawInvitation = try XCTUnwrap(vector["invitation"]?.objectValue)
        guard case let .int(expires)? = rawInvitation["expires"] else { return XCTFail("expires") }
        now = Int64(expires) - 1000
        invitation = try SshPairInvitation.parse(JSONValue.object(rawInvitation).jsonString(), nowMilliseconds: now)
    }

    func message(_ name: String) throws -> PairMessage {
        try XCTUnwrap(PairMessage(json: XCTUnwrap(vector[name]?.objectValue)))
    }

    func string(_ name: String) -> String? {
        if case let .string(value)? = vector[name] { return value }
        return nil
    }

    func testMalformedInvitationErrorsNeverEchoThePairingSecret() {
        XCTAssertThrowsError(try SshPairInvitation.parse("{\"secret\":\"\(invitation.secret)\"", nowMilliseconds: now)) { error in
            XCTAssertEqual(error as? PairingError, .invalidInvitation(.malformed))
            XCTAssertFalse(String(describing: error).contains(invitation.secret))
            XCTAssertFalse(String(reflecting: error).contains(invitation.secret))
            XCTAssertFalse(error.localizedDescription.contains(invitation.secret))
        }
    }

    func testGoDartTranscriptHmacSasAndHostFingerprintsAgree() throws {
        XCTAssertEqual(invitation.auth(.host), string("hostAuth"))
        XCTAssertEqual(invitation.auth(.phone), string("phoneAuth"))
        XCTAssertEqual(invitation.sas(hello: try message("hello"), key: try message("key")), string("sas"))
        let host = try SshPairHost.verify(invitation, hello: try message("hello"))
        XCTAssertEqual(host.address, "test.local")
        XCTAssertEqual(host.username, "testuser")
        XCTAssertEqual(host.port, 22)
        let values = try invitation.open(try message("key"), kind: "key")
        let sealed = try invitation.seal("key", values)
        XCTAssertEqual(sealed.payload, try message("key").payload)
        XCTAssertEqual(sealed.mac, try message("key").mac)
        let receipt = try invitation.open(try message("receipt"), kind: "receipt")
        XCTAssertEqual(receipt.last, .string("installed"))
    }

    func testRejectTamperingCrossSessionReplayRelayCapabilitiesAndQrSubstitution() throws {
        let hello = try message("hello")
        XCTAssertThrowsError(try invitation.open(PairMessage(payload: "AAAA", mac: hello.mac), kind: "hello")) {
            XCTAssertEqual($0 as? PairingError, .authenticationFailed)
        }
        XCTAssertThrowsError(try invitation.open(hello, kind: "receipt")) {
            XCTAssertEqual($0 as? PairingError, .messageMismatch)
        }
        let other = SshPairInvitation(id: PairEncoding.base64([UInt8](repeating: 0, count: 16)), secret: invitation.secret,
                                      expires: invitation.expires, mode: .qr)
        XCTAssertThrowsError(try other.open(hello, kind: "hello")) {
            XCTAssertEqual($0 as? PairingError, .messageMismatch)
        }
        let relay = SshPairInvitation(id: invitation.id, secret: invitation.auth(.phone), expires: invitation.expires, mode: .qr)
        XCTAssertThrowsError(try relay.open(hello, kind: "hello")) {
            XCTAssertEqual($0 as? PairingError, .authenticationFailed)
        }
        let wrongQr = SshPairInvitation(id: invitation.id, secret: invitation.secret, expires: invitation.expires, mode: .qr,
                                        helloHash: PairEncoding.hash("other"))
        XCTAssertThrowsError(try SshPairHost.verify(wrongQr, hello: hello)) {
            XCTAssertEqual($0 as? PairingError, .hostMismatch)
        }
    }

    func testRejectExpiredExtendedUnknownFieldAndNoncanonicalInvitations() throws {
        func parse(_ object: [String: JSONValue], at time: Int64) throws -> SshPairInvitation {
            try SshPairInvitation.parse(JSONValue.object(object).jsonString(), nowMilliseconds: time)
        }
        XCTAssertThrowsError(try parse(rawInvitation, at: invitation.expires)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.expired))
        }
        XCTAssertThrowsError(try parse(rawInvitation, at: now - 10 * 60 * 1000)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.expiryTooFar))
        }
        var extra = rawInvitation
        extra["origin"] = .string("https://evil.test")
        XCTAssertThrowsError(try parse(extra, at: now)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.unknownField))
        }
        var padded = rawInvitation
        padded["secret"] = .string(invitation.secret + "=")
        XCTAssertThrowsError(try parse(padded, at: now)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.badEncoding))
        }
        var noHash = rawInvitation
        noHash["helloHash"] = .null
        XCTAssertThrowsError(try parse(noHash, at: now)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.missingHelloHash))
        }
        var version = rawInvitation
        version["v"] = .int(2)
        XCTAssertThrowsError(try parse(version, at: now)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.unsupportedVersion))
        }
        let link = "shinphony://ssh-pair#" + PairEncoding.base64(Array(try JSONValue.object(rawInvitation).jsonString().utf8))
        XCTAssertEqual(try SshPairInvitation.parse(link, nowMilliseconds: now), invitation)
        XCTAssertThrowsError(try SshPairInvitation.parse(link.replacingOccurrences(of: "ssh-pair", with: "ssh-pair/x"), nowMilliseconds: now)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.badLink))
        }
        XCTAssertThrowsError(try SshPairInvitation.parse(String(repeating: " ", count: 4097), nowMilliseconds: now)) {
            XCTAssertEqual($0 as? PairingError, .invalidInvitation(.tooLong))
        }
    }

    struct Harness {
        let clock: ManualClock
        let keychain: KeychainStore
        let backend: InMemoryKeychainBackend
        let keys: FakeDeviceKeyStore
        let transport: FakePairingTransport
        let live: SshPairInvitation
        let host: SshPairHost

        func client() -> SshPairingClient {
            SshPairingClient(transport: transport, keychain: keychain, deviceKeys: keys, clock: clock)
        }
    }

    func harness(expiresIn: Int64 = 5 * 60 * 1000) async throws -> Harness {
        let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))
        let backend = InMemoryKeychainBackend()
        let nowMs = Int64(clock.wallTime.timeIntervalSince1970 * 1000)
        let command = SshPairInvitation.command(nowMilliseconds: nowMs)
        let live = SshPairInvitation(id: command.id, secret: command.secret, expires: nowMs + expiresIn, mode: .command)
        let fingerprint = "SHA256:" + Data(repeating: 0, count: 32).base64EncodedString().replacingOccurrences(of: "=", with: "")
        let hello = try live.seal("hello", [
            .string("Computer"), .string("test.local"), .int(22), .string("testuser"),
            .array([.string(fingerprint)]), .string(String(repeating: "a", count: 64)), .string("command"),
            .int(Int(live.expires)),
        ])
        let transport = FakePairingTransport(forbidden: live.secret)
        await transport.setReply { _ in
            ["schema": .int(1), "id": .string(live.id), "mode": .string("command"), "expires": .int(Int(live.expires))]
        }
        return Harness(clock: clock, keychain: KeychainStore(backend: backend), backend: backend,
                       keys: FakeDeviceKeyStore(), transport: transport, live: live,
                       host: try SshPairHost.verify(live, hello: hello))
    }

    func testCancellingTheExactPublicKeyReviewNeverSignsOrSendsAGrant() async throws {
        let h = try await harness()
        let client = h.client()
        try await client.begin(h.live)
        do {
            _ = try await client.authorize(host: h.host, biometry: true, review: { _ in false })
            XCTFail("review cancel accepted")
        } catch {
            XCTAssertEqual(error as? PairingError, .reviewCancelled)
        }
        let calls = await h.keys.calls
        XCTAssertEqual(calls.filter { $0 == "create" }.count, 1)
        XCTAssertEqual(calls.filter { $0 == "sign" }.count, 0)
        let sent = await h.transport.sent
        XCTAssertTrue(sent.isEmpty)
        let keySent = await client.keySent
        XCTAssertFalse(keySent)
    }

    func testLostReplyResumesIdenticalCandidateAndProofWithoutGeneratingAnotherKey() async throws {
        let h = try await harness()
        let client = h.client()
        try await client.begin(h.live)
        let id = await client.keyId
        await h.transport.loseReply()
        do {
            _ = try await client.authorize(host: h.host, biometry: true, review: { _ in true })
            XCTFail("lost reply not reported")
        } catch {
            XCTAssertTrue(error is FakePairingTransport.LostReply)
        }
        let keySentAfterLoss = await client.keySent
        XCTAssertTrue(keySentAfterLoss)
        var calls = await h.keys.calls
        XCTAssertEqual(calls.filter { $0 == "sign" }.count, 1)
        XCTAssertEqual(calls.filter { $0 == "create" }.count, 1)

        let resumed = h.client()
        let restored = try await resumed.restore()
        XCTAssertEqual(restored, .resumed)
        let resumedId = await resumed.keyId
        XCTAssertEqual(resumedId, id)
        _ = try await resumed.authorize(host: h.host, biometry: true, review: { _ in
            XCTFail("already reviewed")
            return false
        })
        let sent = await h.transport.sent
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent[0], sent[1])
        calls = await h.keys.calls
        XCTAssertEqual(calls.filter { $0 == "sign" }.count, 1)
        XCTAssertEqual(calls.filter { $0 == "create" }.count, 1)

        let keyMessage = try await XCTUnwrapAsync(await resumed.keyMessage)
        let keyIdText = try XCTUnwrap(id?.rawValue)
        let receipt = try h.live.seal("receipt", [.string(keyIdText), .string(PairEncoding.hash(keyMessage.payload)), .string("installed")])
        try await resumed.verifyReceipt(receipt, key: keyMessage)
        let wrong = try h.live.seal("receipt", [.string(keyIdText), .string("wrong-key"), .string("installed")])
        do {
            try await resumed.verifyReceipt(wrong, key: keyMessage)
            XCTFail("wrong receipt accepted")
        } catch {
            XCTAssertEqual(error as? PairingError, .receiptMismatch)
        }
        try await resumed.finish()
        let after = try await h.client().restore()
        XCTAssertEqual(after, .rescanRequired(.missing))
    }

    func testExpiredSecureJournalForgetsTheSecretAndKeepsOnlyRecoveryMetadata() async throws {
        let h = try await harness()
        let client = h.client()
        try await client.begin(h.live)
        let id = await client.keyId
        h.clock.advance(by: .seconds(6 * 60))
        let resumed = h.client()
        let restored = try await resumed.restore()
        XCTAssertEqual(restored, .rescanRequired(.expired(keySent: false)))
        let item = await h.backend.item(SshPairingClient.journalKey.id)
        let raw = try XCTUnwrap(item.map { String(decoding: $0.data, as: UTF8.self) })
        XCTAssertFalse(raw.contains(h.live.secret))
        XCTAssertEqual(try JSONValue(parsingJSON: raw), .object([
            "keyId": .string(try XCTUnwrap(id?.rawValue)), "keySent": .bool(false), "expired": .bool(true),
        ]))
        let resumedInvitation = await resumed.invitation
        XCTAssertNil(resumedInvitation)
        let resumedKeyId = await resumed.keyId
        XCTAssertEqual(resumedKeyId, id)
    }
}

func XCTUnwrapAsync<T>(_ value: @autoclosure () async throws -> T?, file: StaticString = #filePath, line: UInt = #line) async throws -> T {
    let unwrapped = try await value()
    return try XCTUnwrap(unwrapped, file: file, line: line)
}
