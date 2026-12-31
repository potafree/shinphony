import Foundation
import Security

/// Typed keychain access in the Flutter build's services, accounts and formats. Reads never write or delete,
/// except the one-way copy of a legacy Shinterm credential into its new item; the legacy item is kept.
public actor KeychainStore {
    private let backend: any KeychainBackend

    public init(backend: any KeychainBackend) {
        self.backend = backend
    }

    public func read<Value>(_ key: KeychainKey<Value>) async throws -> MigrationRead<Value> {
        guard let data = try await backend.data(for: key.id) else { return .absent }
        return key.codec.decode(data)
    }

    /// Updates an existing item in place (its accessibility stays) or creates it with the key's accessibility.
    public func write<Value>(_ value: Value, to key: KeychainKey<Value>) async throws {
        let data = try key.codec.encode(value)
        if try await backend.data(for: key.id) != nil {
            try await backend.update(data, for: key.id)
            return
        }
        do {
            try await backend.add(data, for: key.id, accessibility: key.accessibility)
        } catch KeychainError.status(errSecDuplicateItem) {
            try await backend.update(data, for: key.id)
        }
    }

    public func deleteOnUserRequest<Value>(_ key: KeychainKey<Value>) async throws {
        try await backend.delete(key.id, KeychainDeletion(.userRemovedItem))
    }

    /// K1, falling back to the Shinterm item when the new one is absent.
    public func password(forServer serverId: String) async throws -> MigrationRead<String> {
        try await readMigrating(KeychainKeys.serverPassword(serverId), legacy: KeychainKeys.legacyServerPassword(serverId))
    }

    /// K2, falling back to the Shinterm item when the new one is absent.
    public func privateKey(_ keyId: String) async throws -> MigrationRead<String> {
        try await readMigrating(KeychainKeys.privateKey(keyId), legacy: KeychainKeys.legacyPrivateKey(keyId))
    }

    /// The user deleted the saved password: the new item and the Shinterm item both go, so it cannot come back.
    public func deletePassword(forServer serverId: String) async throws {
        let deletion = KeychainDeletion(.userDeletedServerPassword)
        try await backend.delete(KeychainKeys.serverPassword(serverId).id, deletion)
        try await backend.delete(KeychainKeys.legacyServerPassword(serverId), deletion)
    }

    /// The user deleted the imported key: the new item and the Shinterm item both go.
    public func deletePrivateKey(_ keyId: String) async throws {
        let deletion = KeychainDeletion(.userDeletedPrivateKey)
        try await backend.delete(KeychainKeys.privateKey(keyId).id, deletion)
        try await backend.delete(KeychainKeys.legacyPrivateKey(keyId), deletion)
    }

    private func readMigrating(_ key: KeychainKey<String>, legacy: KeychainItemID) async throws -> MigrationRead<String> {
        let current = try await read(key)
        guard case .absent = current else { return current }
        guard let data = try await backend.data(for: legacy) else { return .absent }
        guard let text = String(data: data, encoding: .utf8) else { return .unreadable(.wrongType(expected: .string)) }
        try await write(text, to: key)
        return .ok(text)
    }
}
