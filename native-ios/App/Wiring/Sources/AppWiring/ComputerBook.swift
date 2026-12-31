import Foundation
import ShinL10n
import ShinModels
import ShinStore

public enum ComputerBookError: Error, Equatable, Sendable {
    case notAKey
}

/// The saved computers, their profile secrets and the imported keys. Every write goes through the migration receipt.
public struct ComputerBook: Sendable {
    public let defaults: DefaultsStore
    public let keychain: KeychainStore
    public let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, keychain: KeychainStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.keychain = keychain
        self.receipt = receipt
    }

    public func servers() async -> [ServerProfile] {
        await defaults.read(DefaultsKeys.serverProfiles).value ?? []
    }

    public func keys() async -> [StoredSshKey] {
        await defaults.read(DefaultsKeys.sshKeys).value ?? []
    }

    /// Adds or replaces `profile`. `password`: nil keeps the saved one, empty deletes it. The secrets are written
    /// first, so a refused keychain write leaves the saved computers unchanged.
    public func save(_ profile: ServerProfile, password: String?, jumpPasswords: [String: String]) async throws {
        if let password {
            if password.isEmpty {
                try await keychain.deletePassword(forServer: profile.id)
            } else {
                try await keychain.write(password, to: KeychainKeys.serverPassword(profile.id))
            }
        }
        for (jumpID, secret) in jumpPasswords where !secret.isEmpty {
            guard let jump = profile.jumpChain.first(where: { $0.id == jumpID }) else { continue }
            try await keychain.write(secret, to: KeychainKeys.serverPassword(jump.credentialOwner))
        }
        var servers = await servers()
        if let index = servers.firstIndex(where: { $0.id == profile.id }) {
            servers[index] = profile
        } else {
            servers.append(profile)
        }
        try await defaults.write(servers, to: DefaultsKeys.serverProfiles, receipt: receipt)
    }

    /// The Add/Edit Server sheet's failure line when the keychain refused a secret.
    public static var passwordNotStored: String { L10n.Wiring.passwordNotStored }
    /// The Add/Edit Server sheet's failure line for any other failed write.
    public static var computerNotSaved: String { L10n.Wiring.computerNotSaved }

    /// The editor's save: nil when saved, otherwise the failure the sheet shows inline (it stays open).
    public func editorSave(_ profile: ServerProfile, password: String?, jumpPasswords: [String: String]) async -> String? {
        do {
            try await save(profile, password: password, jumpPasswords: jumpPasswords)
            return nil
        } catch is KeychainError {
            return Self.passwordNotStored
        } catch {
            return Self.computerNotSaved
        }
    }

    /// Saves a copy of a computer under a new id, with its saved password.
    public func duplicate(_ serverID: String) async throws -> ServerProfile? {
        guard var copy = await servers().first(where: { $0.id == serverID }) else { return nil }
        copy.id = UUID().uuidString
        copy.name += " copy"
        let password = try? await keychain.password(forServer: serverID).value
        try await save(copy, password: password ?? nil, jumpPasswords: [:])
        return copy
    }

    public func delete(_ serverID: String) async throws {
        let servers = await servers().filter { $0.id != serverID }
        try await defaults.write(servers, to: DefaultsKeys.serverProfiles, receipt: receipt)
        try await keychain.deletePassword(forServer: serverID)
    }

    /// Stores an imported private key. The text is trimmed to its PEM block with one final newline.
    public func importKey(name: String, text: String, encrypted: Bool) async throws -> StoredSshKey {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("-----BEGIN "), trimmed.hasSuffix("-----") else { throw ComputerBookError.notAKey }
        let key = StoredSshKey(name: name, passphrase: encrypted)
        try await keychain.write(trimmed + "\n", to: KeychainKeys.privateKey(key.id))
        try await defaults.write(await keys() + [key], to: DefaultsKeys.sshKeys, receipt: receipt)
        return key
    }

    /// Deletes an imported key and every reference to it, on targets and on jump hosts.
    public func deleteKey(_ keyID: String) async throws {
        var servers = await servers()
        for index in servers.indices {
            if servers[index].identityKeyId == keyID { servers[index].identityKeyId = nil }
            for jump in servers[index].jumpChain.indices where servers[index].jumpChain[jump].identityKeyId == keyID {
                servers[index].jumpChain[jump].identityKeyId = nil
            }
        }
        try await defaults.write(servers, to: DefaultsKeys.serverProfiles, receipt: receipt)
        try await defaults.write(await keys().filter { $0.id != keyID }, to: DefaultsKeys.sshKeys, receipt: receipt)
        try await keychain.deletePrivateKey(keyID)
    }
}
