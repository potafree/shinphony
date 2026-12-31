import CryptoKit
import Foundation
import ShinAuth
import ShinModels
import ShinStore

/// The write-ahead list of isolated secure slots per parent connection (`ssh.hardwareRouteSecrets.v1.<parent>`).
/// Holds slot ids only; the values live in the ordinary password store.
public protocol RouteSlotStore: Sendable {
    func load() async throws -> [String: [String]]
    func save(_ parentID: String, _ slots: [String]) async throws
}

public actor DefaultsRouteSlotStore: RouteSlotStore {
    private let store: DefaultsStore
    private let receipt: MigrationReceipt

    public init(store: DefaultsStore, receipt: MigrationReceipt) {
        self.store = store
        self.receipt = receipt
    }

    public func load() async throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for (parent, read) in await store.read(DefaultsKeys.hardwareRouteSecrets) {
            switch read {
            case let .ok(slots): result[parent] = slots
            case .unreadable: throw DeviceKeySetupError.invalidRecoveryRecord
            case .absent: continue
            }
        }
        return result
    }

    public func save(_ parentID: String, _ slots: [String]) async throws {
        try await store.write(slots, to: DefaultsKeys.hardwareRouteSecrets.key(parentID), receipt: receipt)
    }
}

/// Isolated copies of a hop's inherited or supplied password, so freezing a route never overwrites a linked saved
/// server's password (M41). A crash before the profile commit leaves the slots listed for the next recovery.
public struct RouteSecretVault: Sendable {
    public let parentID: String
    private let passwords: any OrdinaryPasswordStore
    private let store: any RouteSlotStore

    public init(parentID: String, passwords: any OrdinaryPasswordStore, store: any RouteSlotStore) {
        self.parentID = parentID
        self.passwords = passwords
        self.store = store
    }

    public static func recover(passwords: any OrdinaryPasswordStore, profiles: [ServerProfile],
                               store: any RouteSlotStore) async throws {
        for parentID in try await store.load().keys.sorted() {
            try await RouteSecretVault(parentID: parentID, passwords: passwords, store: store).cleanup(profiles)
        }
    }

    public func copy(_ hop: SshJumpHost, _ value: String) async throws -> String {
        let binding = PairJSON.encode(.array([
            .string(parentID), .string(hop.id), .string(hop.host), .int(hop.port),
            hop.username.map(JSONValue.string) ?? .null, hop.authMethod.map { .string($0.rawValue) } ?? .null,
            hop.identityKeyId.map(JSONValue.string) ?? .null, hop.identityFile.map(JSONValue.string) ?? .null,
            .string(UUID().uuidString.lowercased()),
        ]))
        let slot = "ssh-device-route:" + SHA256.hash(data: Data(binding.utf8)).map { String(format: "%02x", $0) }.joined()
        let slots = try await store.load()[parentID] ?? []
        if !slots.contains(slot) { try await store.save(parentID, slots + [slot]) }
        try await passwords.save(value, owner: slot)
        guard try await passwords.password(owner: slot) == value else { throw DeviceKeySetupError.slotNotSaved }
        return slot
    }

    public func cleanup(_ profiles: [ServerProfile]) async throws {
        var remaining: [String] = []
        for slot in try await store.load()[parentID] ?? [] {
            guard slot.range(of: "^ssh-device-route:[a-f0-9]{64}$", options: .regularExpression) != nil else {
                throw DeviceKeySetupError.invalidRecoveryRecord
            }
            if ServerProfile.needsOrdinaryCredential(profiles, owner: slot) {
                remaining.append(slot)
            } else {
                do {
                    try await passwords.delete(owner: slot)
                } catch {
                    remaining.append(slot)
                }
            }
        }
        try await store.save(parentID, remaining)
        if remaining.contains(where: { !ServerProfile.needsOrdinaryCredential(profiles, owner: $0) }) {
            throw DeviceKeySetupError.cleanupPending
        }
    }
}
