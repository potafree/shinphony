import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

/// agent_distribution_http_test.dart: the real `URLSession` fetcher against a loopback server. Only the dialled
/// address is rewritten; parsing, content encoding, limits, redirects, signature and artifact checks are real, and
/// the product origin check still sees the production URL.
final class HookReleaseHTTPTests: XCTestCase {
    let key = TestReleaseKey(seed: 37)
    let sequence = 2_026_110_601
    let artifact = Data("local HTTP artifact, never executed".utf8)

    func manifest(bytes: Data? = nil, seq: Int? = nil, expires: String? = nil, origin: String? = nil,
                  badSignature: Bool = false) -> Data {
        let data = bytes ?? artifact
        return key.signed(["schema": .int(1), "sequence": .int(seq ?? sequence),
                           "expires": .string(expires ?? iso(Date().addingTimeInterval(86_400))),
                           "targets": .object(["darwin-arm64": TestReleaseKey.target(data, platform: "darwin-arm64",
                                                                                     origin: origin ?? HookRelease.origin)])],
                          badSignature: badSignature)
    }

    struct Fixture {
        let distribution: HookDistribution
        let trust: HookTrustStore
        let server: LoopbackHTTPServer
        let urls: URLRecorder
    }

    func fixture(_ respond: @escaping @Sendable (String) -> HTTPBody) async throws -> Fixture {
        let (defaults, receipt, _) = await memoryDefaults()
        let trust = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        let server = try LoopbackHTTPServer(respond)
        let urls = URLRecorder()
        let fetcher = URLSessionHookReleaseFetcher(connectTimeout: 10, totalTimeout: .seconds(30), route: server.route(recording: urls))
        addTeardownBlock {
            server.stop()
            XCTAssertTrue(urls.all.allSatisfy { HookRelease.isReleaseURL($0) }, "every request used the production origin")
        }
        return Fixture(distribution: HookDistribution(trust: trust, publicKey: key.publicKey, fetcher: fetcher), trust: trust,
                       server: server, urls: urls)
    }

    func prepareError(_ fixture: Fixture) async -> HookReleaseError? {
        do {
            _ = try await fixture.distribution.prepare("darwin-arm64", manifestBytes: nil)
            return nil
        } catch {
            return error as? HookReleaseError ?? .invalid("other:\(error)")
        }
    }

    func testActualHTTPCompressedOrIdentityManifestVerifies() async throws {
        for compressed in [false, true] {
            let raw = manifest()
            let fixture = try await fixture { _ in HTTPBody(bytes: compressed ? gzip(raw) : raw, encoding: compressed ? "gzip" : "identity") }
            let target = try await fixture.distribution.prepare("darwin-arm64", manifestBytes: nil)
            let seq = await fixture.distribution.releaseSequence
            XCTAssertEqual(seq, sequence)
            XCTAssertEqual(target.sha256, sha256(artifact))
            XCTAssertEqual(target.length, artifact.count)
            let known = await fixture.distribution.knowsVerifiedHelperHash(sha256(artifact))
            XCTAssertTrue(known, "compressed=\(compressed)")
        }
    }

    func testActualHTTPBrokenGzipFailsWithoutTrustedReceipt() async throws {
        for corrupt in [Data([31, 139, 0, 0]), gzip(manifest()).prefix(30)] {
            let fixture = try await fixture { _ in HTTPBody(bytes: Data(corrupt), encoding: "gzip") }
            let error = await prepareError(fixture)
            XCTAssertNotNil(error)
            XCTAssertFalse(error?.isTransport ?? true, "a broken encoding is not a network failure: \(String(describing: error))")
            let known = await fixture.trust.knowsVerifiedHelperHash(sha256(artifact))
            let stored = await fixture.trust.lastSequence()
            XCTAssertFalse(known)
            XCTAssertNil(stored)
        }
    }

    func testActualHTTPDecodedGzipSizeIsCappedBeforeJSONParsing() async throws {
        let compressed = gzip(Data(repeating: 32, count: 1024 * 1024 + 1))
        XCTAssertLessThan(compressed.count, 4096)
        let fixture = try await fixture { _ in HTTPBody(bytes: compressed, encoding: "gzip") }
        let error = await prepareError(fixture)
        XCTAssertEqual(error, .invalid("release_too_large"))
    }

    func testActualHTTPIdentityContentLengthSizeIsCapped() async throws {
        let fixture = try await fixture { _ in HTTPBody(bytes: Data(repeating: 32, count: 1024 * 1024 + 1)) }
        let error = await prepareError(fixture)
        XCTAssertEqual(error, .transport("release_download_failed"))
    }

    func testActualHTTPRedirectIsNotFollowed() async throws {
        let fixture = try await fixture { _ in HTTPBody(bytes: Data(), status: 302) }
        let error = await prepareError(fixture)
        XCTAssertEqual(error, .transport("release_download_failed"))
        XCTAssertEqual(fixture.server.requests.count, 1)
    }

    func testActualGzipHTTPPreservesInvalidRejection() async throws {
        for invalid in ["signature", "expired", "rollback", "origin"] {
            let raw = manifest(seq: invalid == "rollback" ? HookRelease.minimumSequence - 1 : nil,
                               expires: invalid == "expired" ? "2020-01-01T00:00:00Z" : nil,
                               origin: invalid == "origin" ? "https://untrusted.invalid" : nil,
                               badSignature: invalid == "signature")
            let fixture = try await fixture { _ in HTTPBody(bytes: gzip(raw), encoding: "gzip") }
            let error = await prepareError(fixture)
            XCTAssertNotNil(error, invalid)
            XCTAssertFalse(error?.isTransport ?? true, invalid)
            let known = await fixture.trust.knowsVerifiedHelperHash(sha256(artifact))
            XCTAssertFalse(known, invalid)
        }
    }

    func testHTTPGzipIsDecodedOnceGzipArtifactBytesKeepTheirFormatAndHash() async throws {
        let file = gzip(Data("artifact itself has a gzip format".utf8))
        let wire = gzip(file)
        XCTAssertGreaterThan(wire.count, file.count)
        let signed = gzip(manifest(bytes: file))
        let fixture = try await fixture { path in
            path.hasSuffix("manifest.json") ? HTTPBody(bytes: signed, encoding: "gzip") : HTTPBody(bytes: wire, encoding: "gzip")
        }
        let result = try await fixture.distribution.load("darwin-arm64")
        XCTAssertEqual(fixture.server.requests.filter { !$0.hasSuffix("manifest.json") }.count, 1)
        XCTAssertEqual(result, file)
        XCTAssertEqual(Array(result.prefix(2)), [31, 139])
    }

    func testActualHTTPArtifactWrongMismatchFails() async throws {
        for wrong in ["hash", "length"] {
            let expected = Data("expected artifact \(wrong)".utf8)
            let supplied = wrong == "hash" ? Data(repeating: 1, count: expected.count) : expected.dropFirst()
            let signed = gzip(manifest(bytes: expected))
            let wire = gzip(Data(supplied))
            let fixture = try await fixture { path in
                path.hasSuffix("manifest.json") ? HTTPBody(bytes: signed, encoding: "gzip") : HTTPBody(bytes: wire, encoding: "gzip")
            }
            do {
                _ = try await fixture.distribution.load("darwin-arm64")
                XCTFail("\(wrong) mismatch accepted")
            } catch {
                XCTAssertEqual(error as? HookReleaseError, .invalid("artifact_mismatch"), wrong)
            }
        }
    }

    /// Tier H only: off unless `SHINPHONY_HOOK_LIVE=1` (Astra). The production manifest, the built-in key, no artifact.
    func testDefaultProductionURLAndBuiltInPublicKeyManifestOnly() async throws {
        try requireLive()
        let (defaults, receipt, _) = await memoryDefaults()
        let recorder = URLRecorder()
        let distribution = HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt),
                                            fetcher: URLSessionHookReleaseFetcher(route: { recorder.add($0); return $0 }))
        let targets = try await distribution.computerPairingTargets()
        XCTAssertFalse(targets.isEmpty)
        XCTAssertEqual(recorder.all.map(\.absoluteString), [HookRelease.origin + HookRelease.manifestPath])
    }

    // MARK: Criteria: gzip content encoding (M38), ≥ 2

    func testGzipContentEncodingDecodesALargeManifestWithinTheLimitOnce() async throws {
        let raw = key.signed(["schema": .int(1), "sequence": .int(sequence), "expires": .string(iso(Date().addingTimeInterval(86_400))),
                              "padding": .string(String(repeating: "p", count: 600_000)),
                              "targets": .object(["darwin-arm64": TestReleaseKey.target(artifact, platform: "darwin-arm64")])])
        let wire = gzip(raw)
        XCTAssertLessThan(wire.count, raw.count / 10)
        let fixture = try await fixture { _ in HTTPBody(bytes: wire, encoding: "gzip") }
        let target = try await fixture.distribution.prepare("darwin-arm64", manifestBytes: nil)
        XCTAssertEqual(target.sha256, sha256(artifact))
    }

    func testGzipFailuresAreVerificationNotTransport() async throws {
        // A gzip body that decodes to text that is not a manifest: rejected as invalid, trust untouched.
        let fixture = try await fixture { _ in HTTPBody(bytes: gzip(Data("not json".utf8)), encoding: "gzip") }
        let error = await prepareError(fixture)
        XCTAssertEqual(error, .invalid("release_manifest_malformed"))
        let stored = await fixture.trust.lastSequence()
        XCTAssertNil(stored)
    }

    func testANetworkFailureIsTransport() async throws {
        let fetcher = URLSessionHookReleaseFetcher(connectTimeout: 5, totalTimeout: .seconds(20)) { url in
            URL(string: "http://127.0.0.1:9\(url.path)")!
        }
        let (defaults, receipt, _) = await memoryDefaults()
        let distribution = HookDistribution(trust: HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey),
                                            publicKey: key.publicKey, fetcher: fetcher)
        do {
            _ = try await distribution.prepare("darwin-arm64", manifestBytes: nil)
            XCTFail("closed port answered")
        } catch {
            XCTAssertEqual((error as? HookReleaseError)?.isTransport, true, "\(error)")
        }
    }
}
