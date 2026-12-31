import CryptoKit
import Foundation
import ShinStore

/// Release trust kept on the phone (U31): the highest sequence seen, and the helper hashes taken from verified
/// manifests, in the Flutter app's keys (`agent_release_sequence`, `agent.verifiedHelperHashes.v1.<sha256(key)>`).
///
/// Reads are public. Writes are internal: only `HookDistribution` writes, and only after a signature, expiry,
/// rollback and target check passed (R13, M29). No UI can write a helper hash (R16).
public actor HookTrustStore {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt
    private let hashesKey: DefaultsKey<[String]>
    static let maximumHashes = 128

    public init(defaults: DefaultsStore, receipt: MigrationReceipt, publicKey: String = HookRelease.publicKey) {
        self.defaults = defaults
        self.receipt = receipt
        let digest = SHA256.hash(data: Data(base64Encoded: publicKey) ?? Data())
        hashesKey = DefaultsKeys.verifiedHelperHashes.key(digest.map { String(format: "%02x", $0) }.joined())
    }

    /// The highest release sequence this phone verified, or nil.
    public func lastSequence() async -> Int? {
        (await defaults.read(DefaultsKeys.agentReleaseSequence)).value.map(Int.init)
    }

    /// Whether `hash` came from a verified manifest. A host or QR claim alone is never in this list.
    public func knowsVerifiedHelperHash(_ hash: String) async -> Bool {
        guard HookRelease.isHash(hash) else { return false }
        return (await defaults.read(hashesKey)).value?.contains(hash) ?? false
    }

    func recordVerified(sequence: Int, hash: String) async throws {
        guard HookRelease.isHash(hash) else { throw HookReleaseError.trustWriteFailed }
        do {
            try await defaults.write(Int64(sequence), to: DefaultsKeys.agentReleaseSequence, receipt: receipt)
            var hashes = ((await defaults.read(hashesKey)).value ?? []).filter(HookRelease.isHash)
            if !hashes.contains(hash) { hashes.append(hash) }
            try await defaults.write(Array(hashes.suffix(Self.maximumHashes)), to: hashesKey, receipt: receipt)
        } catch {
            throw HookReleaseError.trustWriteFailed
        }
    }
}
