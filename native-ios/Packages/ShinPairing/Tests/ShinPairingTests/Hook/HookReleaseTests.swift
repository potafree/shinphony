import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

/// agent_distribution_test.dart and the manifest criteria of NR-60: signature, expiry, rollback (U31).
final class HookManifestTests: XCTestCase {
    let key = TestReleaseKey(seed: 7)
    let now = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01

    func signed(_ sequence: Int, _ expires: String, extra: [String: JSONValue] = [:]) -> Data {
        key.signed(["schema": .int(1), "sequence": .int(sequence), "expires": .string(expires)].merging(extra) { $1 })
    }

    /// Tier H only: off unless `SHINPHONY_HOOK_LIVE=1` (Astra). Downloads and verifies a real signed artifact.
    func testPublicSignedReleaseDownload() async throws {
        try requireLive()
        let (defaults, receipt, _) = await memoryDefaults()
        let distribution = HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt),
                                            fetcher: URLSessionHookReleaseFetcher())
        let bytes = try await distribution.load("linux-amd64")
        let sequence = await distribution.releaseSequence
        XCTAssertGreaterThanOrEqual(sequence ?? 0, HookRelease.minimumSequence)
        XCTAssertGreaterThan(bytes.count, 1_000_000)
    }

    func testValidIndependentlySignedManifest() throws {
        let manifest = try HookManifest.verify(signed(10, "2030-01-01T00:00:00Z"), publicKey: key.publicKey, now: now,
                                               minimumSequence: 10)
        XCTAssertEqual(manifest.sequence, 10)
    }

    func testRollbackAndExpiredReleasesRejected() {
        for raw in [signed(9, "2030-01-01T00:00:00Z"), signed(10, "2025-01-01T00:00:00Z")] {
            XCTAssertThrowsError(try HookManifest.verify(raw, publicKey: key.publicKey, now: now, minimumSequence: 10)) {
                XCTAssertEqual($0 as? HookReleaseError, .invalid("release_expired_or_downgraded"))
            }
        }
    }

    func testTamperedAndWrongSignaturesRejected() throws {
        let raw = signed(10, "2030-01-01T00:00:00Z")
        // The built-in production key did not sign this.
        XCTAssertThrowsError(try HookManifest.verify(raw, now: now, minimumSequence: 1))
        var envelope = try XCTUnwrap(JSONValue(parsingJSON: String(decoding: raw, as: UTF8.self)).objectValue)
        envelope["payload"] = .string(Data(#"{"schema":1}"#.utf8).base64EncodedString())
        XCTAssertThrowsError(try HookManifest.verify(Data(PairJSON.encode(.object(envelope)).utf8), publicKey: key.publicKey,
                                                     now: now, minimumSequence: 1)) {
            XCTAssertEqual($0 as? HookReleaseError, .invalid("release_signature_invalid"))
        }
    }

    // MARK: Criteria (≥ 2 each)

    func testSignatureZeroBytesAndOtherKeyAreRejected() {
        let payload = Data(PairJSON.encode(.object(["schema": .int(1), "sequence": .int(10), "expires": .string("2030-01-01T00:00:00Z")])).utf8)
        for raw in [key.envelope(payload, badSignature: true), TestReleaseKey(seed: 8).envelope(payload)] {
            XCTAssertThrowsError(try HookManifest.verify(raw, publicKey: key.publicKey, now: now, minimumSequence: 1)) {
                XCTAssertEqual($0 as? HookReleaseError, .invalid("release_signature_invalid"))
            }
        }
    }

    func testSignatureCoversEveryPayloadByteAndTheKeyMustBeEd25519() throws {
        let raw = signed(10, "2030-01-01T00:00:00Z")
        var envelope = try XCTUnwrap(JSONValue(parsingJSON: String(decoding: raw, as: UTF8.self)).objectValue)
        guard case let .string(text)? = envelope["payload"], var payload = Data(base64Encoded: text) else { return XCTFail() }
        payload[payload.count - 2] ^= 1
        envelope["payload"] = .string(payload.base64EncodedString())
        XCTAssertThrowsError(try HookManifest.verify(Data(PairJSON.encode(.object(envelope)).utf8), publicKey: key.publicKey,
                                                     now: now, minimumSequence: 1))
        XCTAssertThrowsError(try HookManifest.verify(raw, publicKey: "not a key", now: now, minimumSequence: 1)) {
            XCTAssertEqual($0 as? HookReleaseError, .invalid("release_signature_invalid"))
        }
    }

    func testExpiryIsExclusiveAndUnparseableExpiryFailsClosed() {
        XCTAssertThrowsError(try HookManifest.verify(signed(10, "2026-01-01T00:00:00Z"), publicKey: key.publicKey, now: now,
                                                     minimumSequence: 1), "expiring exactly now is expired")
        XCTAssertNoThrow(try HookManifest.verify(signed(10, "2026-01-01T00:00:01.5+00:00"), publicKey: key.publicKey, now: now,
                                                 minimumSequence: 1))
        for bad in ["tomorrow", "2030-13-01", ""] {
            XCTAssertThrowsError(try HookManifest.verify(signed(10, bad), publicKey: key.publicKey, now: now, minimumSequence: 1))
        }
    }

    func testExpiryHonoursOffsetsAndFractions() throws {
        // 2026-01-01T00:30:00+01:00 is 2025-12-31T23:30Z: already expired.
        XCTAssertThrowsError(try HookManifest.verify(signed(10, "2026-01-01T00:30:00+01:00"), publicKey: key.publicKey,
                                                     now: now, minimumSequence: 1))
        let manifest = try HookManifest.verify(signed(10, "2026-01-01T00:00:00.123456Z"), publicKey: key.publicKey,
                                               now: now, minimumSequence: 1)
        XCTAssertEqual(manifest.expires.timeIntervalSince(now), 0.123456, accuracy: 0.001)
    }

    func testRollbackBelowTheBuiltInFloorAndBelowTheStoredSequence() async throws {
        let (defaults, receipt, _) = await memoryDefaults()
        let trust = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        let artifact = Data("helper".utf8)
        func manifest(_ sequence: Int) -> Data {
            key.signed(["schema": .int(1), "sequence": .int(sequence), "expires": .string("2099-01-01T00:00:00Z"),
                        "targets": .object(["darwin-arm64": TestReleaseKey.target(artifact, platform: "darwin-arm64")])])
        }
        let distribution = HookDistribution(trust: trust, publicKey: key.publicKey,
                                            fetcher: ClosureFetcher { _, _ in throw HookReleaseError.transport("offline") })
        // Below the floor every build ships with.
        do {
            _ = try await distribution.prepare("darwin-arm64", manifestBytes: manifest(HookRelease.minimumSequence - 1))
            XCTFail("rollback below the floor accepted")
        } catch {
            XCTAssertEqual(error as? HookReleaseError, .invalid("release_expired_or_downgraded"))
        }
        _ = try await distribution.prepare("darwin-arm64", manifestBytes: manifest(2_026_120_101))
        let stored = await trust.lastSequence()
        XCTAssertEqual(stored, 2_026_120_101)
        // Below what this phone verified before (U31), though above the floor.
        do {
            _ = try await distribution.prepare("darwin-arm64", manifestBytes: manifest(2_026_120_100))
            XCTFail("rollback below the stored sequence accepted")
        } catch {
            XCTAssertEqual(error as? HookReleaseError, .invalid("release_expired_or_downgraded"))
        }
        let after = await trust.lastSequence()
        XCTAssertEqual(after, 2_026_120_101)
    }

    func testRollbackChecksTheIntegerSequenceAndSchema() {
        let base: [String: JSONValue] = ["schema": .int(1), "expires": .string("2030-01-01T00:00:00Z")]
        for manifest in [base.merging(["sequence": .string("10")]) { $1 }, base.merging(["sequence": .double(10.5)]) { $1 },
                         base.merging(["sequence": .int(10), "schema": .int(2)]) { $1 }] {
            XCTAssertThrowsError(try HookManifest.verify(key.signed(manifest), publicKey: key.publicKey, now: now, minimumSequence: 1))
        }
    }

    func testTargetShapeAndOriginAreChecked() throws {
        let artifact = Data("x".utf8)
        let hash = sha256(artifact)
        let cases: [(JSONValue, String)] = [
            (TestReleaseKey.target(artifact, platform: "darwin-arm64", origin: "https://untrusted.invalid"), "invalid_release_origin"),
            (.object(["length": .int(0), "sha256": .string(hash), "url": .string("\(HookRelease.origin)/agent/targets/agent/\(hash).darwin-arm64")]), "invalid_release_target"),
            (.object(["length": .int(1), "sha256": .string(hash), "url": .string("\(HookRelease.origin)/agent/targets/agent/\(hash).linux-amd64")]), "invalid_release_target"),
            (.object(["length": .int(1), "sha256": .string("../x"), "url": .string("\(HookRelease.origin)/agent/x")]), "invalid_release_target"),
        ]
        for (target, code) in cases {
            let manifest = try HookManifest.verify(signed(10, "2030-01-01T00:00:00Z", extra: ["targets": .object(["darwin-arm64": target])]),
                                                   publicKey: key.publicKey, now: now, minimumSequence: 1)
            XCTAssertThrowsError(try manifest.target("darwin-arm64")) { XCTAssertEqual(($0 as? HookReleaseError)?.code, code) }
        }
    }

    func testOversizedManifestIsRejectedBeforeParsing() {
        XCTAssertThrowsError(try HookManifest.verify(Data(repeating: 32, count: 1024 * 1024 + 1), publicKey: key.publicKey)) {
            XCTAssertEqual($0 as? HookReleaseError, .invalid("release_manifest_too_large"))
        }
    }
}
