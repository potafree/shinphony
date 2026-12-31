import Foundation
import Security
import ShinStore

public enum KeychainSeamHealth: Equatable, Sendable {
    case present
    case absent
    case unreadable(reason: String)
}

/// Read-only probes for the critical Keychain items of data_migration.md §3.
public protocol MigrationKeychainChecking: Sendable {
    func password(serverId: String) async -> KeychainSeamHealth
    func privateKey(keyId: String) async -> KeychainSeamHealth
    func notificationOwner(lane: String) async -> KeychainSeamHealth
    func phoneTagSecret() async -> KeychainSeamHealth
    func protectedPassword(id: String, binding: String) async -> KeychainSeamHealth
    func notificationKey(hostId: String) async -> KeychainSeamHealth
    func deviceKey(keyId: String) async -> KeychainSeamHealth
}

/// Reads the Flutter keychain items without ever writing or deleting them.
public struct KeychainHealthScanner: MigrationKeychainChecking {
    private static let protectedPasswordService = "net.potafree.shinphony.ssh-password.biometry.v1"
    private static let deviceKeyTagPrefix = "net.potafree.shinphony.ssh."

    private let backend: any KeychainBackend
    private let deviceKeyCheck: @Sendable (String) async -> KeychainSeamHealth

    public init(backend: any KeychainBackend) {
        self.init(backend: backend, deviceKeyCheck: { keyId in
            KeychainHealthScanner.secureEnclaveHealth(keyId: keyId)
        })
    }

    public init(
        backend: any KeychainBackend,
        deviceKeyCheck: @escaping @Sendable (String) async -> KeychainSeamHealth
    ) {
        self.backend = backend
        self.deviceKeyCheck = deviceKeyCheck
    }

    public func password(serverId: String) async -> KeychainSeamHealth {
        await read(KeychainKeys.serverPassword(serverId).id, validate: Self.utf8Text)
    }

    public func privateKey(keyId: String) async -> KeychainSeamHealth {
        await read(KeychainKeys.privateKey(keyId).id, validate: Self.utf8Text)
    }

    public func notificationOwner(lane: String) async -> KeychainSeamHealth {
        await read(KeychainKeys.notificationOwner(lane: lane).id, validate: Self.utf8Text)
    }

    public func phoneTagSecret() async -> KeychainSeamHealth {
        await read(KeychainKeys.phoneTagSecret.id, validate: Self.utf8Text)
    }

    public func protectedPassword(id: String, binding: String) async -> KeychainSeamHealth {
        let item = KeychainItemID(service: Self.protectedPasswordService, account: id + "." + binding)
        return await read(item, validate: Self.utf8Text)
    }

    public func notificationKey(hostId: String) async -> KeychainSeamHealth {
        let item = KeychainItemID(service: KeychainKeys.notifyE2EService, account: hostId, group: .shared)
        return await read(item, validate: { $0.count == 32 })
    }

    public func deviceKey(keyId: String) async -> KeychainSeamHealth {
        await deviceKeyCheck(keyId)
    }

    private func read(_ id: KeychainItemID, validate: @Sendable (Data) -> Bool) async -> KeychainSeamHealth {
        do {
            guard let data = try await backend.data(for: id) else { return .absent }
            return validate(data) ? .present : .unreadable(reason: "malformed")
        } catch {
            return .unreadable(reason: "keychain")
        }
    }

    private static func utf8Text(_ data: Data) -> Bool {
        !data.isEmpty && String(data: data, encoding: .utf8) != nil
    }

    public static func secureEnclaveHealth(keyId: String) -> KeychainSeamHealth {
        let query: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrApplicationTag as String: Data((deviceKeyTagPrefix + keyId).utf8),
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationUI as String: kSecUseAuthenticationUIFail,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess { return .present }
        if status == errSecItemNotFound { return .absent }
        return .unreadable(reason: "keychain")
    }
}
