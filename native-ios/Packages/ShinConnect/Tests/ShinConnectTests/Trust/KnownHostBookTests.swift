import Foundation
import ShinConnect
import ShinModels
import ShinStore
import XCTest

final class KnownHostBookTests: XCTestCase {
    private func entry(_ host: String, port: Int = 22, keyType: String = "ssh-ed25519",
                       fingerprint: String) -> KnownHostEntry {
        KnownHostEntry(host: host, port: port, keyType: keyType, fingerprint: fingerprint,
                       trustedAt: "2026-12-01T00:00:00.000Z")
    }

    private let ed25519 = "ssh-ed25519"
    private let ecdsa = "ecdsa-sha2-nistp256"

    func testAHostWithNoStoredKeyIsUnknown() {
        let book = KnownHostBook([entry("other.example", fingerprint: "SHA256:aaa")])
        XCTAssertEqual(book.check(host: "target.example", port: 22, algorithm: ed25519, fingerprint: "SHA256:aaa"), .unknown)
        XCTAssertEqual(book.check(host: "other.example", port: 2222, algorithm: ed25519, fingerprint: "SHA256:aaa"), .unknown)
    }

    func testTheStoredKeyIsTrusted() {
        let book = KnownHostBook([entry("target.example", fingerprint: "SHA256:aaa")])
        XCTAssertEqual(book.check(host: "target.example", port: 22, algorithm: ed25519, fingerprint: "SHA256:aaa"), .trusted)
    }

    func testAnotherKeyOfTheSameSchemeIsAChange() {
        let book = KnownHostBook([entry("target.example", fingerprint: "SHA256:aaa")])
        XCTAssertEqual(book.check(host: "target.example", port: 22, algorithm: ed25519, fingerprint: "SHA256:bbb"),
                       .changed(previousFingerprint: "SHA256:aaa"))
    }

    func testAKeyStoredInAnotherFingerprintSchemeIsUnknownNotChanged() {
        let book = KnownHostBook([entry("target.example", fingerprint: "MD5:12:34")])
        XCTAssertEqual(book.check(host: "target.example", port: 22, algorithm: ed25519, fingerprint: "SHA256:bbb"), .unknown)
    }

    func testTrustingReplacesOnlyThatHostAndPortAndKeepsUnknownFields() {
        var kept = entry("other.example", fingerprint: "SHA256:other")
        kept.unknownFields = ["note": .string("kept")]
        let book = KnownHostBook([kept, entry("target.example", fingerprint: "MD5:12:34")])
        let next = book.trusting(host: "target.example", port: 22, algorithm: "ssh-ed25519",
                                 fingerprint: "SHA256:new", trustedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(next.entries.count, 2)
        XCTAssertEqual(next.entries.first, kept)
        XCTAssertEqual(next.entries.last?.fingerprint, "SHA256:new")
        XCTAssertEqual(next.entries.last?.keyType, "ssh-ed25519")
        XCTAssertEqual(next.entries.last?.trustedAt, "1970-01-01T00:00:00.000Z")
        XCTAssertEqual(next.check(host: "target.example", port: 22, algorithm: ed25519, fingerprint: "SHA256:new"), .trusted)
    }

    // MARK: - #728: one trusted key per key type

    /// A Dart-migrated ed25519 entry and a server that shows its ECDSA key: a first-seen key, not a changed one.
    func testAMigratedEd25519EntryAndAPresentedECDSAKeyIsUnknownNotChanged() {
        let book = KnownHostBook([entry("127.0.0.1", fingerprint: "SHA256:ed-key")])
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ecdsa, fingerprint: "SHA256:ec-key"), .unknown)
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ed25519, fingerprint: "SHA256:ed-key"), .trusted)
    }

    // MARK: - #733: the previous key type of an unknown key

    /// A host with an ed25519 entry that shows an ECDSA key: the book reports the trusted ed25519 entry as the
    /// previous type, while a store of the presented type is not "another type".
    func testAStoredOtherTypeIsReportedAsThePreviouslyTrustedType() {
        let book = KnownHostBook([entry("target.example", fingerprint: "SHA256:ed-key")])
        let previous = book.previouslyTrustedOtherType(host: "target.example", port: 22, algorithm: ecdsa)
        XCTAssertEqual(previous?.keyType, ed25519)
        XCTAssertEqual(previous?.fingerprint, "SHA256:ed-key")
        XCTAssertNil(book.previouslyTrustedOtherType(host: "target.example", port: 22, algorithm: ed25519))
        XCTAssertNil(book.previouslyTrustedOtherType(host: "new.example", port: 22, algorithm: ecdsa))
    }

    /// An entry without a key type may be any type (fail closed), so it is never "another type" to name.
    func testAnEntryWithoutAKeyTypeIsNotAnotherType() {
        let book = KnownHostBook([entry("target.example", keyType: "", fingerprint: "SHA256:old")])
        XCTAssertNil(book.previouslyTrustedOtherType(host: "target.example", port: 22, algorithm: ecdsa))
    }

    func testTheSameTypeWithAnotherFingerprintIsChanged() {
        let book = KnownHostBook([entry("127.0.0.1", fingerprint: "SHA256:ed-key"),
                                  entry("127.0.0.1", keyType: ecdsa, fingerprint: "SHA256:ec-key")])
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ed25519, fingerprint: "SHA256:ed-other"),
                       .changed(previousFingerprint: "SHA256:ed-key"))
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ecdsa, fingerprint: "SHA256:ec-other"),
                       .changed(previousFingerprint: "SHA256:ec-key"))
    }

    /// dartssh2 may store the RSA signature method; the key blob always says `ssh-rsa`. Same key type.
    func testRSASignatureMethodsAreOneKeyType() {
        let book = KnownHostBook([entry("127.0.0.1", keyType: "rsa-sha2-512", fingerprint: "SHA256:rsa-key")])
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: "ssh-rsa", fingerprint: "SHA256:rsa-other"),
                       .changed(previousFingerprint: "SHA256:rsa-key"))
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: "ssh-rsa", fingerprint: "SHA256:rsa-key"),
                       .trusted)
    }

    /// An entry whose type is not recorded may be any type: a different key stays a change (fail closed).
    func testAnEntryWithoutAKeyTypeStillCatchesAChange() {
        let book = KnownHostBook([entry("127.0.0.1", keyType: "", fingerprint: "SHA256:old")])
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ecdsa, fingerprint: "SHA256:new"),
                       .changed(previousFingerprint: "SHA256:old"))
    }

    /// Trusting a second key type keeps the first, and the first stays first: Dart reads the first entry of a
    /// host:port, so a rollback still trusts the key it negotiated.
    func testTrustingASecondTypeKeepsTheFirstAndItStaysFirst() {
        let migrated = entry("127.0.0.1", fingerprint: "SHA256:ed-key")
        let book = KnownHostBook([migrated]).trusting(host: "127.0.0.1", port: 22, algorithm: ecdsa,
                                                      fingerprint: "SHA256:ec-key",
                                                      trustedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(book.entries.count, 2)
        XCTAssertEqual(book.entries.first, migrated)
        XCTAssertEqual(book.entries.last?.keyType, ecdsa)
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ed25519, fingerprint: "SHA256:ed-key"), .trusted)
        XCTAssertEqual(book.check(host: "127.0.0.1", port: 22, algorithm: ecdsa, fingerprint: "SHA256:ec-key"), .trusted)
    }

    func testTrustingTheSameTypeAgainReplacesOnlyThatType() {
        let book = KnownHostBook([entry("127.0.0.1", fingerprint: "SHA256:ed-key"),
                                  entry("127.0.0.1", keyType: ecdsa, fingerprint: "SHA256:ec-key")])
            .trusting(host: "127.0.0.1", port: 22, algorithm: ecdsa, fingerprint: "SHA256:ec-new",
                      trustedAt: Date(timeIntervalSince1970: 0))
        XCTAssertEqual(book.entries.map(\.fingerprint), ["SHA256:ed-key", "SHA256:ec-new"])
    }

    func testTheTrustedTypesOfAHostAreItsHostKeyPreference() {
        let book = KnownHostBook([entry("127.0.0.1", fingerprint: "SHA256:ed-key"),
                                  entry("other.example", keyType: "ssh-rsa", fingerprint: "SHA256:rsa"),
                                  entry("127.0.0.1", keyType: ecdsa, fingerprint: "SHA256:ec-key"),
                                  entry("127.0.0.1", keyType: "", fingerprint: "SHA256:untyped")])
        XCTAssertEqual(book.hostKeyAlgorithms(host: "127.0.0.1", port: 22), [ed25519, ecdsa])
        XCTAssertEqual(book.hostKeyAlgorithms(host: "127.0.0.1", port: 2222), [])
    }
}

final class StoredKnownHostsTests: XCTestCase {
    private let storedName = DefaultsKeys.knownHosts.storedName

    private func records(_ values: [String: DefaultsValue]) async -> (StoredKnownHosts, InMemoryDefaultsBackend) {
        let backend = InMemoryDefaultsBackend(values: values)
        let store = DefaultsStore(backend: backend)
        let receipt = await store.migrationRead().receipt
        return (StoredKnownHosts(store: store, receipt: receipt), backend)
    }

    func testAbsentU3ReadsAsAnEmptyBook() async {
        let (records, _) = await records([:])
        let read = await records.load()
        XCTAssertEqual(read, .readable(KnownHostBook()))
    }

    func testU3IsReadInTheFlutterShapeIncludingLegacyFingerprintSHA256() async {
        let json = #"[{"host":"target.example","port":2222,"keyType":"ssh-ed25519","fingerprintSHA256":"SHA256:aaa","trustedAt":"2026-12-01T00:00:00.000"}]"#
        let (records, _) = await records([storedName: .string(json)])
        guard case .readable(let book) = await records.load() else { return XCTFail("U3 should read") }
        XCTAssertEqual(book.check(host: "target.example", port: 2222, algorithm: "ssh-ed25519", fingerprint: "SHA256:aaa"), .trusted)
    }

    func testASavedBookIsWrittenBackToU3AndReadsBack() async throws {
        let (records, backend) = await records([:])
        let book = KnownHostBook().trusting(host: "target.example", port: 22, algorithm: "ssh-ed25519",
                                            fingerprint: "SHA256:aaa", trustedAt: Date(timeIntervalSince1970: 0))
        let saved = await records.save(book)
        XCTAssertEqual(saved, .saved)
        guard case .string(let raw)? = await backend.snapshot()[storedName] else { return XCTFail("U3 is a JSON string") }
        let decoded = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [[String: Any]])
        XCTAssertEqual(decoded.first?["host"] as? String, "target.example")
        XCTAssertEqual(decoded.first?["port"] as? Int, 22)
        XCTAssertEqual(decoded.first?["fingerprint"] as? String, "SHA256:aaa")
        XCTAssertEqual(decoded.first?["keyType"] as? String, "ssh-ed25519")
        let read = await records.load()
        XCTAssertEqual(read, .readable(book))
    }

    func testUnreadableU3IsReportedAndItsBytesAreNeverRewritten() async {
        let (records, backend) = await records([storedName: .string("{not json")])
        let read = await records.load()
        XCTAssertEqual(read, .unreadable)
        let book = KnownHostBook().trusting(host: "target.example", port: 22, algorithm: "ssh-ed25519",
                                            fingerprint: "SHA256:aaa", trustedAt: Date(timeIntervalSince1970: 0))
        let saved = await records.save(book)
        XCTAssertEqual(saved, .notSaved)
        let raw = await backend.snapshot()[storedName]
        XCTAssertEqual(raw, .string("{not json"))
        let mutations = await backend.mutationCount
        XCTAssertEqual(mutations, 0)
    }
}
