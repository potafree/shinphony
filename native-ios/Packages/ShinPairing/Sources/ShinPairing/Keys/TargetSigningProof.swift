import Foundation
import ShinAuth

/// Marks the sign-in to a route's final target. The SSH layer runs the target's authentication inside
/// `targetAuthentication(_:)`; signatures a jump host's sign-in asks for are made outside it and never count as proof
/// that the target accepted a key (M41).
public enum TargetSigning {
    @TaskLocal static var isTarget = false
    @TaskLocal static var proof: UUID?

    public static func targetAuthentication<T: Sendable>(_ body: () async throws -> T) async rethrows -> T {
        try await $isTarget.withValue(true) { try await body() }
    }
}

/// A `DeviceKeyStore` that records which key was used to sign a final target's sign-in. The same instance is given to
/// the SSH layer as its signer source, so `prove(_:_:)` sees the real signer calls (M22), not a connection result.
public actor ObservedDeviceKeyStore: DeviceKeyStore {
    private let base: any DeviceKeyStore
    private var targetUses: [UUID: Set<DeviceKeyID>] = [:]

    public init(_ base: any DeviceKeyStore) {
        self.base = base
    }

    /// Runs `body` and reports whether `id` signed a final target's authentication inside it.
    public nonisolated func prove<T: Sendable>(_ id: DeviceKeyID, _ body: () async throws -> T) async throws
        -> (value: T, signed: Bool) {
        let session = UUID()
        await open(session)
        do {
            let value = try await TargetSigning.$proof.withValue(session) { try await body() }
            return (value, await close(session).contains(id))
        } catch {
            _ = await close(session)
            throw error
        }
    }

    private func open(_ session: UUID) { targetUses[session] = [] }

    private func close(_ session: UUID) -> Set<DeviceKeyID> { targetUses.removeValue(forKey: session) ?? [] }

    private func record(_ id: DeviceKeyID, succeeded: Bool) {
        guard succeeded, TargetSigning.isTarget, let session = TargetSigning.proof, targetUses[session] != nil else { return }
        targetUses[session]?.insert(id)
    }

    public func publicKey(_ id: DeviceKeyID) async -> AuthOutcome<String> { await base.publicKey(id) }

    public func create(_ id: DeviceKeyID, biometry: Bool) async -> AuthOutcome<String> {
        await base.create(id, biometry: biometry)
    }

    public func sign(_ id: DeviceKeyID, data: Data) async -> AuthOutcome<DeviceKeySignature> {
        let outcome = await base.sign(id, data: data)
        record(id, succeeded: outcome.value != nil)
        return outcome
    }

    public func signingKey(_ id: DeviceKeyID) async -> AuthOutcome<DeviceSigningKey> {
        let outcome = await base.signingKey(id)
        record(id, succeeded: outcome.value != nil)
        return outcome
    }

    public func delete(_ id: DeviceKeyID) async -> AuthOutcome<Bool> { await base.delete(id) }
    public func hasOpenWindow() async -> Bool { await base.hasOpenWindow() }
    public func configure(_ window: UnlockWindow) async { await base.configure(window) }
    public func lockNow() async { await base.lockNow() }
}
