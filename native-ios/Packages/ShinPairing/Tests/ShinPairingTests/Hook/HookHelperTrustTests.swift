import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

/// pairing_helper_trust_test.dart (TF 159: a Windows helper was never trusted) and the helperHash criteria: the
/// writer, the reader and the trust source tested together (M29); no hash from an unknown source (R13).
final class HookHelperTrustTests: XCTestCase {
    let key = TestReleaseKey(seed: 71)

    func helper(_ platform: String) -> Data { Data("\(platform) helper".utf8) }

    func signedManifest(_ platforms: [String], sshPairing: Bool = true, badSignature: Bool = false) -> Data {
        var targets: [String: JSONValue] = [:]
        for platform in platforms { targets[platform] = TestReleaseKey.target(helper(platform), platform: platform) }
        var manifest: [String: JSONValue] = ["schema": .int(1), "sequence": .int(2_026_111_602),
                                             "expires": .string(iso(Date().addingTimeInterval(86_400))), "targets": .object(targets)]
        if sshPairing { manifest["sshPairing"] = .int(1) }
        return key.signed(manifest, badSignature: badSignature)
    }

    func catalog(_ raw: Data) async -> (HookDistribution, ClosureFetcher, HookTrustStore) {
        let (defaults, receipt, _) = await memoryDefaults()
        let trust = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        let fetcher = ClosureFetcher { _, _ in raw }
        return (HookDistribution(trust: trust, publicKey: key.publicKey, fetcher: fetcher), fetcher, trust)
    }

    func testASignedPlatformHelperIsTrustedWithoutAnArtifactDownload() async throws {
        for platform in ["windows-amd64", "windows-arm64"] {
            let (distribution, fetcher, _) = await catalog(signedManifest(HookRelease.helperPlatforms))
            let hash = sha256(helper(platform))
            let trusted = try await distribution.verifyPairingHelperHash(hash)
            XCTAssertEqual(trusted, hash)
            XCTAssertEqual(fetcher.paths, ["/agent/stable/manifest.json"])
        }
    }

    func testAHashOutsideEverySignedTargetIsNotTrusted() async {
        let (distribution, _, _) = await catalog(signedManifest(HookRelease.helperPlatforms))
        do {
            _ = try await distribution.verifyPairingHelperHash(String(repeating: "d", count: 64))
            XCTFail("trusted an unsigned hash")
        } catch {
            XCTAssertEqual(error as? HookReleaseError, .invalid("untrusted_pairing_helper"))
        }
    }

    func testAnUnsignedManifestTrustsNothingWindowsIncluded() async {
        let (distribution, _, trust) = await catalog(signedManifest(HookRelease.helperPlatforms, badSignature: true))
        let hash = sha256(helper("windows-amd64"))
        do {
            _ = try await distribution.verifyPairingHelperHash(hash)
            XCTFail("trusted a hash from a tampered manifest")
        } catch {
            XCTAssertEqual(error as? HookReleaseError, .invalid("release_signature_invalid"))
        }
        let known = await trust.knowsVerifiedHelperHash(hash)
        XCTAssertFalse(known)
    }

    func testTheSetupCommandStillListsOnlyThePlatformsItInstalls() async throws {
        let (distribution, _, _) = await catalog(signedManifest(HookRelease.helperPlatforms))
        let targets = try await distribution.computerPairingTargets()
        XCTAssertEqual(Set(targets.keys), Set(HookRelease.installPlatforms))
        XCTAssertFalse(targets.keys.contains { $0.hasPrefix("windows") })
    }

    // MARK: M29 / R13 / R16

    /// The writer (`prepare` after verification), the reader (`knowsVerifiedHelperHash`) and the trust source (the
    /// signature) together: the same hash is unknown before, written only by a verified manifest, read back by a
    /// fresh store on the same defaults, and a pairing then trusts it without another read.
    func testHelperHashWriterReaderAndTrustSourceTogether() async throws {
        let (defaults, receipt, backend) = await memoryDefaults()
        let raw = signedManifest(HookRelease.helperPlatforms)
        let hash = sha256(helper("linux-arm64"))
        let first = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        let before = await first.knowsVerifiedHelperHash(hash)
        XCTAssertFalse(before)
        let writer = HookDistribution(trust: first, publicKey: key.publicKey, fetcher: ClosureFetcher { _, _ in raw })
        _ = try await writer.prepare("linux-arm64", manifestBytes: nil)
        // The Flutter key: agent.verifiedHelperHashes.v1.<sha256(public key)>.
        let snapshot = await backend.snapshot()
        let digest = sha256(Data(base64Encoded: key.publicKey)!)
        XCTAssertEqual(snapshot["flutter.agent.verifiedHelperHashes.v1.\(digest)"], .stringList([hash]))
        XCTAssertEqual(snapshot["flutter.agent_release_sequence"], .int(2_026_111_602))
        let reader = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        let known = await reader.knowsVerifiedHelperHash(hash)
        XCTAssertTrue(known)
        let offline = ClosureFetcher { _, _ in throw HookReleaseError.transport("offline") }
        let pairing = HookDistribution(trust: reader, publicKey: key.publicKey, fetcher: offline)
        let trusted = try await pairing.verifyPairingHelperHash(hash)
        XCTAssertEqual(trusted, hash)
        XCTAssertTrue(offline.paths.isEmpty, "a known hash needs no manifest read")
        // Another trust root keeps its own list: the hash is unknown there.
        let other = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: TestReleaseKey(seed: 72).publicKey)
        let foreign = await other.knowsVerifiedHelperHash(hash)
        XCTAssertFalse(foreign)
    }

    /// R13: no failure path writes a hash: a bad signature, an expired or rolled-back manifest, a bad target, an
    /// unsupported platform, and the host's own claim.
    func testNoHelperHashIsWrittenFromAnUnknownSource() async throws {
        let (defaults, receipt, backend) = await memoryDefaults()
        let trust = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        let platform = "darwin-arm64"
        let good: [String: JSONValue] = ["schema": .int(1), "sequence": .int(2_026_111_602),
                                         "expires": .string("2099-01-01T00:00:00Z"),
                                         "targets": .object([platform: TestReleaseKey.target(helper(platform), platform: platform)])]
        let bad: [Data] = [
            key.signed(good, badSignature: true),
            key.signed(good.merging(["expires": .string("2020-01-01T00:00:00Z")]) { $1 }),
            key.signed(good.merging(["sequence": .int(1)]) { $1 }),
            key.signed(good.merging(["targets": .object([platform: TestReleaseKey.target(helper(platform), platform: platform, origin: "https://evil.invalid")])]) { $1 }),
            key.signed(good.merging(["targets": .object([:])]) { $1 }),
        ]
        for raw in bad {
            let distribution = HookDistribution(trust: trust, publicKey: key.publicKey, fetcher: ClosureFetcher { _, _ in raw })
            _ = try? await distribution.prepare(platform, manifestBytes: raw)
        }
        // A host's claimed hash is a candidate only.
        let empty = signedManifest([])
        let distribution = HookDistribution(trust: trust, publicKey: key.publicKey,
                                            fetcher: ClosureFetcher { _, _ in empty })
        _ = try? await distribution.verifyPairingHelperHash(String(repeating: "e", count: 64))
        let snapshot = await backend.snapshot()
        XCTAssertTrue(snapshot.keys.allSatisfy { !$0.contains("verifiedHelperHashes") && !$0.contains("agent_release_sequence") },
                      "\(snapshot.keys)")
    }

    /// R16: the helper trust has no public writer; a UI holding the store can only read.
    func testTheHelperCacheExposesOnlyReadAPIs() throws {
        let source = try String(contentsOf: URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("../../../Sources/ShinPairing/Hook/HookTrustStore.swift").standardizedFileURL, encoding: .utf8)
        let publicFuncs = source.components(separatedBy: "\n").filter { $0.contains("public func") }
        XCTAssertEqual(publicFuncs.count, 2, "\(publicFuncs)")
        XCTAssertTrue(publicFuncs.allSatisfy { $0.contains("lastSequence") || $0.contains("knowsVerifiedHelperHash") })
        XCTAssertTrue(source.contains("    func recordVerified("), "the writer stays internal")
    }

    func testTheVerifiedHashListKeepsTheNewest128() async throws {
        let (defaults, receipt, _) = await memoryDefaults()
        let trust = HookTrustStore(defaults: defaults, receipt: receipt, publicKey: key.publicKey)
        for index in 0..<130 {
            try await trust.recordVerified(sequence: 2_026_111_602, hash: sha256(Data("h\(index)".utf8)))
        }
        let oldest = await trust.knowsVerifiedHelperHash(sha256(Data("h0".utf8)))
        let newest = await trust.knowsVerifiedHelperHash(sha256(Data("h129".utf8)))
        XCTAssertFalse(oldest)
        XCTAssertTrue(newest)
    }
}

/// computer_installation_test.dart and codex_backend_guidance_test.dart (moved from NR-54 and NR-44).
final class ComputerInstallationTests: XCTestCase {
    actor Catalog: ComputerInstallation.Catalog {
        var hash: String? = ComputerInstallation.reviewedBootstrapHash
        func set(_ value: String?) { hash = value }
        var computerPairingBootstrapHash: String? { hash }
        func computerPairingTargets() async throws -> [String: HookReleaseTarget] {
            var out: [String: HookReleaseTarget] = [:]
            for platform in HookRelease.installPlatforms {
                out[platform] = HookReleaseTarget(platform: platform, sha256: String(repeating: "a", count: 64), length: 1,
                                                  url: URL(string: HookRelease.origin)!)
            }
            return out
        }
    }

    func invitation() -> SshPairInvitation { SshPairInvitation.command(nowMilliseconds: 1_000) }

    func testTheAppPinMatchesReviewedSourceKeptOutsideItsResourceBundle() throws {
        let script = try Data(contentsOf: Fixtures.repoRoot.appendingPathComponent("tool/fixtures/pairing_install.sh"))
        XCTAssertEqual(sha256(script), ComputerInstallation.reviewedBootstrapHash)
        // The native App bundle carries no shell source.
        let app = Fixtures.repoRoot.appendingPathComponent("native-ios/App")
        let files = FileManager.default.enumerator(atPath: app.path)?.compactMap { $0 as? String } ?? []
        XCTAssertFalse(files.contains { $0.hasSuffix(".sh") || $0.contains("pairing_install") })
    }

    func testMatchingSignedCatalogRetainsThePinnedImmutableCommand() async throws {
        let install = ComputerInstallation(catalog: Catalog())
        try await install.prepare()
        let command = try await install.command(invitation(), dryRun: true)
        let hash = ComputerInstallation.reviewedBootstrapHash
        XCTAssertTrue(command.contains("/agent/bootstrap/\(hash).sh"))
        XCTAssertTrue(command.contains("[ \"$h\" = \"\(hash)\" ] || exit 3"))
        XCTAssertTrue(command.contains("--dry-run"))
        let targets = await install.targets
        XCTAssertEqual(targets?.count, 4)
    }

    func testAMissingOrChangedSignedBootstrapPinCannotPrepareACommand() async throws {
        for invalid in [nil, String(repeating: "b", count: 64)] {
            let catalog = Catalog()
            await catalog.set(invalid)
            let install = ComputerInstallation(catalog: catalog)
            do {
                try await install.prepare()
                XCTFail("prepared with \(String(describing: invalid))")
            } catch {
                XCTAssertEqual(error as? ComputerInstallation.Failure, .installerChanged)
            }
            do {
                _ = try await install.command(invitation())
                XCTFail("command without prepare")
            } catch {
                XCTAssertEqual(error as? ComputerInstallation.Failure, .notPrepared)
            }
        }
    }

    func testARejectedCatalogRefreshClearsPreviouslyPreparedCommands() async throws {
        let catalog = Catalog()
        let install = ComputerInstallation(catalog: catalog)
        try await install.prepare()
        await catalog.set(String(repeating: "b", count: 64))
        do {
            try await install.prepare()
            XCTFail("prepared a changed installer")
        } catch {}
        let targets = await install.targets
        let hash = await install.bootstrapHash
        XCTAssertNil(targets)
        XCTAssertNil(hash)
        do {
            _ = try await install.command(invitation())
            XCTFail("stale command")
        } catch {
            XCTAssertEqual(error as? ComputerInstallation.Failure, .notPrepared)
        }
    }

    func testSharedBackendWarningPreservesConsentBoundary() {
        for code in ["codex_shared_backend_running", "codex_shared_backend_enabled"] {
            let message = codexBackendGuidance(["schema": .int(1), "code": .string(code)])
            XCTAssertTrue(message.contains("not ready"))
            XCTAssertTrue(message.contains("--no-daemon"))
            XCTAssertTrue(message.contains("requires your confirmation"))
            XCTAssertFalse(message.contains("Setup complete"))
        }
    }

    func testMissingFutureAndMaliciousOutputAreNotTreatedAsHealthy() {
        for data: [String: JSONValue] in [[:], ["schema": .int(2), "code": .string("codex_shared_backend_running")],
                                          ["schema": .int(1), "code": .string("SECRET")]] {
            let message = codexBackendGuidance(data)
            XCTAssertTrue(message.contains("could not be fully verified"))
            XCTAssertFalse(message.contains("SECRET"))
        }
    }
}
