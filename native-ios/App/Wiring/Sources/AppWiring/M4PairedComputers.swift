import Foundation
import OnboardingUI
import ShinAuth
import ShinL10n
import ShinModels
import ShinPairing
import ShinStore

/// Host-key pins a saved computer must present before its key login is proven ("Save and verify later").
public protocol HostPinSource: Sendable {
    func hostPins(serverID: String) async -> Set<String>?
}

/// The computers pairing saved: the profile (`ssh-pair-<invitation>`), the device key's list entry, and the
/// migration journal record (`ssh.hardwareMigration.v1.<id>`) in the Flutter build's shape. A record in
/// `pendingVerification` keeps the hello's host-key pins until the first connect proves the key login.
public struct PairedComputerStore: HostPinSource {
    public static let pending = "pendingVerification"
    public static let complete = "complete"

    public let book: ComputerBook
    public let journal: DefaultsDeviceKeyMigrationJournal

    public init(defaults: DefaultsStore, receipt: MigrationReceipt, keychain: KeychainStore) {
        book = ComputerBook(defaults: defaults, keychain: keychain, receipt: receipt)
        journal = DefaultsDeviceKeyMigrationJournal(store: defaults, receipt: receipt)
    }

    public func servers() async -> [ServerProfile] { await book.servers() }

    /// Saves the profile and its key entry, then the journal record. `pins` only for a pending verification.
    public func persist(_ profile: ServerProfile, publicKey: String, phase: String, pins: Set<String>?,
                        helperHash: String) async throws {
        if let keyId = profile.identityKeyId, await !book.keys().contains(where: { $0.id == keyId }) {
            try await book.addKeyEntry(StoredSshKey(id: keyId, name: L10n.Wiring.keyNameThisDevice(profile.name),
                                                    comment: "Secure Enclave · Face ID"))
        }
        try await book.save(profile, password: nil, jumpPasswords: [:])
        guard await book.servers().first(where: { $0.id == profile.id }) == profile else {
            throw PairingServiceFailure.failure(L10n.Wiring.pairingNotSaved)
        }
        var record: [String: JSONValue] = [
            "schema": .int(1), "target": .string(DeviceKeyRoute.targetText(profile)),
            "keyId": .string(profile.identityKeyId ?? ""), "publicKey": .string(publicKey), "phase": .string(phase),
            "verifiedHelperHash": .string(helperHash),
        ]
        if let pins {
            record["route"] = .string("[]")
            record["pins"] = .array(pins.sorted().map(JSONValue.string))
        }
        try await journal.write(profile.id, record)
    }

    public func hostPins(serverID: String) async -> Set<String>? {
        guard let record = try? await journal.read(serverID), record["phase"] == .string(Self.pending),
              case let .array(values)? = record["pins"] else { return nil }
        let pins = values.compactMap { value -> String? in
            if case let .string(text) = value { return text }
            return nil
        }
        guard !pins.isEmpty, pins.count == values.count else { return nil }
        return Set(pins)
    }

    /// The paired computers still waiting for their first proven connect (the list says "Not connected yet").
    public func pendingVerification() async -> [String] {
        var ids: [String] = []
        for server in await servers() where DeleteComputerWiring.deviceKeyID(of: server) != nil {
            if await hostPins(serverID: server.id) != nil { ids.append(server.id) }
        }
        return ids
    }

    /// The first connect proved the key for the profile's current target (which the user may have edited).
    public func completeAfterConnect(_ server: ServerProfile) async throws {
        guard var record = try await journal.read(server.id), record["phase"] == .string(Self.pending) else { return }
        record["phase"] = .string(Self.complete)
        record["target"] = .string(DeviceKeyRoute.targetText(server))
        record["pins"] = nil
        record["route"] = nil
        try await journal.write(server.id, record)
    }

    /// TF 161: profiles paired before the fix carry `COMPUTER\user`; store the plain user and move the key record's
    /// target with it. A failure keeps the loaded profiles.
    public func migratePairedUsers() async -> [ServerProfile] {
        let loaded = await servers()
        var migrated = loaded
        for (index, server) in loaded.enumerated() {
            guard let user = PairingUser.migratedUser(server) else { continue }
            var next = server
            next.username = user
            do {
                try await book.save(next, password: nil, jumpPasswords: [:])
                if var record = try await journal.read(server.id),
                   record["target"] == .string(DeviceKeyRoute.targetText(server)) {
                    record["target"] = .string(DeviceKeyRoute.targetText(next))
                    try await journal.write(server.id, record)
                }
                migrated[index] = next
            } catch {
                return loaded
            }
        }
        return migrated
    }

    /// The target-hop check the pool runs with these pins: only a pinned fingerprint passes, and no pins pass nothing.
    public static func accepts(fingerprint: String, pins: Set<String>) -> Bool {
        !pins.isEmpty && pins.contains(fingerprint)
    }
}

extension ComputerBook {
    /// Adds a key list entry without key text (a Secure Enclave device key lives in the enclave).
    public func addKeyEntry(_ key: StoredSshKey) async throws {
        try await defaults.write(await keys() + [key], to: DefaultsKeys.sshKeys, receipt: receipt)
    }
}
