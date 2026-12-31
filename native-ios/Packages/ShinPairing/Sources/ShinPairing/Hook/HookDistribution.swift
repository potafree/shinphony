import CryptoKit
import Foundation
import ShinModels

/// What the Hook checks and installs need from the signed release. `HookDistribution` is the real one.
public protocol HookReleaseCatalog: Sendable {
    /// Verifies the manifest (`manifestBytes` when the host fetched it, else the phone fetches it) and returns the
    /// target for `platform`. Records the trust only after every check passed.
    func prepare(_ platform: String, manifestBytes: Data?) async throws -> HookReleaseTarget
    /// The artifact bytes, checked against the target's length and hash.
    func loadPrepared(_ target: HookReleaseTarget) async throws -> Data
    /// The sequence of the last verified manifest, or nil before one.
    var releaseSequence: Int? { get async }
    /// The signed automatic-update policy of the last verified manifest.
    var updatePolicy: JSONValue? { get async }
}

/// The signed Hook distribution (agent_distribution.dart). Every manifest is verified against `publicKey` and the
/// stored minimum sequence (U31); helper hashes enter `HookTrustStore` only from a verified target (M29, R13).
public actor HookDistribution: HookReleaseCatalog {
    private let publicKey: String
    private let fetcher: any HookReleaseFetcher
    private let trust: HookTrustStore
    private let now: @Sendable () -> Date
    private var manifest: HookManifest?
    private var verifiedArtifacts: [(String, Data)] = []

    public init(trust: HookTrustStore, publicKey: String = HookRelease.publicKey,
                fetcher: any HookReleaseFetcher = URLSessionHookReleaseFetcher(),
                now: @escaping @Sendable () -> Date = Date.init) {
        self.publicKey = publicKey
        self.fetcher = fetcher
        self.trust = trust
        self.now = now
    }

    public var releaseSequence: Int? { manifest?.sequence }
    public var updatePolicy: JSONValue? { manifest?.updatePolicy }
    public var computerPairingBootstrapHash: String? { manifest?.bootstrapHash }

    public func prepare(_ platform: String, manifestBytes: Data? = nil) async throws -> HookReleaseTarget {
        let raw: Data
        if let manifestBytes { raw = manifestBytes } else { raw = try await get(HookRelease.manifestURL, HookRelease.manifestLimit) }
        let stored = await trust.lastSequence() ?? HookRelease.minimumSequence
        let verified = try HookManifest.verify(raw, publicKey: publicKey, now: now(),
                                               minimumSequence: max(stored, HookRelease.minimumSequence))
        manifest = verified
        let target = try verified.target(platform)
        try await trust.recordVerified(sequence: verified.sequence, hash: target.sha256)
        return target
    }

    public func load(_ platform: String) async throws -> Data {
        try await loadPrepared(prepare(platform))
    }

    public func loadPrepared(_ target: HookReleaseTarget) async throws -> Data {
        let bytes: Data
        if let cached = verifiedArtifacts.first(where: { $0.0 == target.sha256 })?.1 {
            bytes = cached
        } else {
            bytes = try await get(target.url, target.length)
        }
        guard bytes.count == target.length, Self.hex(SHA256.hash(data: bytes)) == target.sha256 else {
            throw HookReleaseError.invalid("artifact_mismatch")
        }
        if !verifiedArtifacts.contains(where: { $0.0 == target.sha256 }) {
            if verifiedArtifacts.count >= 2 { verifiedArtifacts.removeFirst() }
            verifiedArtifacts.append((target.sha256, bytes))
        }
        return bytes
    }

    /// Read API for the helper trust a pairing needs (R16: nothing outside this type writes it).
    public func knowsVerifiedHelperHash(_ hash: String) async -> Bool {
        await trust.knowsVerifiedHelperHash(hash)
    }

    /// A host or QR claim is only a candidate: trusted when this phone verified it before, or when a signed target of
    /// any platform (Windows included) carries it. Reads the manifest only, never an artifact.
    public func verifyPairingHelperHash(_ candidate: String) async throws -> String {
        guard HookRelease.isHash(candidate) else { throw HookReleaseError.invalid("untrusted_pairing_helper") }
        if await trust.knowsVerifiedHelperHash(candidate) { return candidate }
        let hashes = Set(try await signedTargets(HookRelease.helperPlatforms).values.map(\.sha256))
        guard hashes.contains(candidate) else { throw HookReleaseError.invalid("untrusted_pairing_helper") }
        return candidate
    }

    /// The four POSIX targets the setup command installs, from one verified manifest read.
    public func computerPairingTargets() async throws -> [String: HookReleaseTarget] {
        let targets = try await signedTargets(HookRelease.installPlatforms)
        guard HookRelease.installPlatforms.allSatisfy({ targets[$0] != nil }) else {
            throw HookReleaseError.invalid("unsupported_platform")
        }
        return targets
    }

    private func signedTargets(_ platforms: [String]) async throws -> [String: HookReleaseTarget] {
        let raw = try await get(HookRelease.manifestURL, HookRelease.manifestLimit)
        var targets: [String: HookReleaseTarget] = [:]
        for platform in platforms {
            do {
                targets[platform] = try await prepare(platform, manifestBytes: raw)
            } catch HookReleaseError.invalid("unsupported_platform") {
                continue
            }
        }
        guard manifest?.sshPairing == true else { throw HookReleaseError.sshPairingUnsupported }
        return targets
    }

    private func get(_ url: URL, _ limit: Int) async throws -> Data {
        guard HookRelease.isReleaseURL(url) else { throw HookReleaseError.invalid("invalid_release_origin") }
        return try await fetcher.fetch(url, limit: limit)
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
