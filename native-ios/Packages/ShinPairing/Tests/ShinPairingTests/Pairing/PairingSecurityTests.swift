import Foundation
import ShinAuthTesting
import ShinKitTesting
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

final class PairingFixtureDecodeTests: XCTestCase {
    func decodeHookFixture(_ name: String, _ object: [String: JSONValue]) throws {
        switch name {
        case "pair-input.json", "pair-update-input.json", "pairing-status-input.json":
            _ = try HookPairInput(object: object)
        case "pair-update-output.json", "pair-update-other-output.json":
            _ = try HookPairUpdateResult(object: object)
        case "pairing-status-output.json", "pairing-status-untagged.json":
            _ = try HookPairingStatus(object: object)
        case "pairings-json-output.json", "pairings-stdin-output.json":
            let report = try XCTUnwrap(HostPairingsReport.parse(object, hostId: "h", ownProfile: "B", afterNewPairing: false))
            guard case let .array(rows)? = object["pairings"] else { throw PairingError.invalidResponse }
            XCTAssertEqual(report.pairings.count, rows.count, name)
        case "pairings-stdin-input.json":
            XCTAssertEqual(try HookPairingsInput(object: object).retireProfiles, ["A"])
        case "retire-profile-output.json":
            XCTAssertEqual(try HookRetireResult(object: object).retired, "C")
        case "retire-unknown-output.json":
            XCTAssertEqual(HookErrorOutput.code(object), "unknown_profile")
        default:
            XCTFail("no decoder for \(name)")
        }
    }


    func testEveryPairingsFixtureDecodes() throws {
        let files = try FileManager.default.contentsOfDirectory(atPath: Fixtures.pairingsDir.path).filter { $0.hasSuffix(".json") }.sorted()
        XCTAssertEqual(files.count, 12)
        for file in files {
            let object = try Fixtures.pairingObject(file)
            XCTAssertNoThrow(try decodeHookFixture(file, object), file)
        }
        XCTAssertEqual(try HookPairingStatus(object: Fixtures.pairingObject("pairing-status-untagged.json")).phoneTagged, false)
        XCTAssertEqual(try HookPairingStatus(object: Fixtures.pairingObject("pairing-status-output.json")).phoneTagged, true)
        XCTAssertEqual(try HookPairingStatus(object: ["paired": .bool(true), "e2eSupported": .bool(true), "future": .int(1)]).phoneTagged, nil)
        XCTAssertThrowsError(try HookPairingStatus(object: ["e2eSupported": .bool(true)])) {
            XCTAssertEqual($0 as? PairingError, .invalidResponse)
        }
        let schema = try Fixtures.schema
        XCTAssertNotNil(schema["$defs"]?.objectValue?["pairing"])
    }

    func testSshPairV1FixtureDecodes() throws {
        let vector = try Fixtures.object("fixtures/ssh-pair-v1.json")
        let raw = try XCTUnwrap(vector["invitation"]?.objectValue)
        guard case let .int(expires)? = raw["expires"] else { return XCTFail("expires") }
        let invitation = try SshPairInvitation.parse(JSONValue.object(raw).jsonString(), nowMilliseconds: Int64(expires) - 1)
        XCTAssertEqual(invitation.mode, .qr)
        for name in ["hello", "key", "receipt"] {
            XCTAssertNotNil(PairMessage(json: try XCTUnwrap(vector[name]?.objectValue)), name)
        }
        XCTAssertNotNil(PairMessage(json: try XCTUnwrap(vector["key"]?.objectValue))?.proof)
        var unknown = try XCTUnwrap(vector["hello"]?.objectValue)
        unknown["future"] = .string("tolerated")
        XCTAssertNotNil(PairMessage(json: unknown))
    }

    func testSessionKeysFixtureDecodes() throws {
        let object = try Fixtures.object("fixtures/session_keys.json")
        guard case let .array(keys)? = object["keys"] else { return XCTFail("keys") }
        XCTAssertEqual(keys.count, 7)
        for key in keys {
            let fields = try XCTUnwrap(key.objectValue)
            guard case .string? = fields["agent"], case .string? = fields["thread"], case let .string(session)? = fields["session"] else {
                return XCTFail("session key row")
            }
            XCTAssertNotNil(session.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        }
    }
}

final class PairingSecurityTests: XCTestCase {
    func testTheSameSecretWithTwoFingerprintsGivesTwoUnrelatedTags() async throws {
        let secret = String(repeating: "5a", count: 32)
        let tags = PhoneTags(store: MemoryPhoneSecretStore(value: secret))
        let a = try await tags.forHostKey("SHA256:" + String(repeating: "A", count: 43))
        let b = try await tags.forHostKey("SHA256:" + String(repeating: "B", count: 43))
        XCTAssertNotEqual(a, b)
        let bitsA = Array(a.utf8), bitsB = Array(b.utf8)
        XCTAssertLessThan(zip(bitsA, bitsB).filter { $0 == $1 }.count, 8)
        XCTAssertFalse(a.contains(secret.prefix(8)))
        XCTAssertFalse(b.contains(secret.prefix(8)))
        XCTAssertFalse(a.hasPrefix(String(b.prefix(4))))
    }

    func testThePhoneSecretLivesOnlyInTheKeychainAfterFirstUnlockThisDeviceOnly() async throws {
        let backend = InMemoryKeychainBackend()
        let tags = PhoneTags(store: KeychainPhoneSecretStore(keychain: KeychainStore(backend: backend)))
        _ = try await tags.forHostKey("SHA256:aaaa")
        let item = try await XCTUnwrapAsync(await backend.item(KeychainKeys.phoneTagSecret.id))
        XCTAssertEqual(item.accessibility, .afterFirstUnlockThisDeviceOnly)
        XCTAssertEqual(KeychainKeys.phoneTagSecret.id.account, "shinphony.phoneTag.secret.v1")
        let secret = String(decoding: item.data, as: UTF8.self)
        XCTAssertNotNil(secret.range(of: "^[0-9a-f]{64}$", options: .regularExpression))
        let defaults = UserDefaults.standard.dictionaryRepresentation().values.map { String(describing: $0) }.joined() // review-lint: allow NR13 the test proves the secret is not in the real defaults
        XCTAssertFalse(defaults.contains(secret))
        let journal = await backend.item(SshPairingClient.journalKey.id)
        XCTAssertNil(journal)
        XCTAssertEqual(SshPairingClient.journalKey.accessibility, .whenUnlockedThisDeviceOnly)
    }

    func testTheSecretNeverAppearsInDescriptionErrorsOrLogs() async throws {
        let store = MemoryPhoneSecretStore()
        let tags = PhoneTags(store: store)
        _ = try await tags.forHostKey("SHA256:aaaa")
        let phoneSecret = try await XCTUnwrapAsync(await store.value)
        let invitation = SshPairInvitation.command(nowMilliseconds: 1_800_000_000_000)
        let texts = [String(describing: tags), String(reflecting: tags),
                     String(describing: invitation), String(reflecting: invitation),
                     String(describing: Mirror(reflecting: invitation).children.map { "\($0.label ?? ""):\($0.value)" })]
            + PairingError.allExamples.flatMap { [String(describing: $0), String(reflecting: $0), $0.localizedDescription] }
        for text in texts {
            XCTAssertFalse(text.contains(phoneSecret), text)
            XCTAssertFalse(text.contains(invitation.secret), text)
        }
        let sources = Fixtures.repoRoot.appendingPathComponent("native-ios/Packages/ShinPairing/Sources")
        let enumerator = try XCTUnwrap(FileManager.default.enumerator(atPath: sources.path))
        var swiftFiles = 0
        for case let path as String in enumerator.allObjects where path.hasSuffix(".swift") {
            swiftFiles += 1
            let text = try String(contentsOf: sources.appendingPathComponent(path), encoding: .utf8)
            for logger in ["print(", "NSLog(", "os_log(", "Logger(", "debugPrint(", "dump("] {
                XCTAssertFalse(text.contains(logger), "\(path) calls \(logger)")
            }
        }
        XCTAssertGreaterThan(swiftFiles, 0)
    }

    func testAnUnreadableInProgressPairingRequiresARescan() async throws {
        let clock = ManualClock(wallTime: Date(timeIntervalSince1970: 1_800_000_000))
        func restore(_ raw: String?) async throws -> PairingRestore {
            let backend = InMemoryKeychainBackend()
            if let raw {
                let rawKey = KeychainKey("K6", SshPairingClient.journalKey.id, .whenUnlockedThisDeviceOnly, KeychainCodec<String>.utf8)
                try await KeychainStore(backend: backend).write(raw, to: rawKey)
            }
            let client = SshPairingClient(transport: FakePairingTransport(), keychain: KeychainStore(backend: backend),
                                          deviceKeys: FakeDeviceKeyStore(), clock: clock)
            let result = try await client.restore()
            let invitation = await client.invitation
            XCTAssertNil(invitation)
            return result
        }
        let keyId = "se-p256:12345678-1234-1234-1234-123456789abc"
        let nowMs = 1_800_000_000_000
        let future = #"{"v":2,"id":"AAECAwQFBgcICQoLDA0ODw","secret":"AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8","expires":\#(nowMs + 60000),"mode":"command"}"#
        let missingResult = try await restore(nil)
        XCTAssertEqual(missingResult, .rescanRequired(.missing))
        let corrupt = try await restore("{not json")
        XCTAssertEqual(corrupt, .rescanRequired(.unreadable))
        let binary = try await restore("\u{1}\u{2}")
        XCTAssertEqual(binary, .rescanRequired(.unreadable))
        let otherVersion = try await restore(#"{"invitation":\#(future),"keyId":"\#(keyId)","keySent":false}"#)
        XCTAssertEqual(otherVersion, .rescanRequired(.otherVersion))
        let badKey = try await restore(#"{"invitation":\#(future.replacingOccurrences(of: "\"v\":2", with: "\"v\":1")),"keyId":"rsa:1","keySent":false}"#)
        XCTAssertEqual(badKey, .rescanRequired(.unreadable))
    }
}
