import Foundation
import SettingsUI
import ShinAuth
import ShinKit
import ShinL10n
import ShinModels
import ShinStore

/// One device-key removal the delete-computer flow asks for: the computer and the key it logs in with.
public struct DeviceKeyRevokeRequest: Equatable, Sendable {
    public let hostId: String
    public let keyId: String

    public init(hostId: String, keyId: String) {
        self.hostId = hostId
        self.keyId = keyId
    }
}

public enum DeviceKeySeamError: Error, Equatable, Sendable {
    /// A fixed sentence for the person: never a host, user, key or secret.
    case failed(String)

    public var message: String {
        switch self {
        case let .failed(text):
            return text
        }
    }
}

/// The seam between the app and `ShinPairing.DeviceKeySetup` (NR-58/NR-59): device-key removal. NR-99b supplies it
/// (`LiveDeviceKeySeam` over the stores in `DeviceKeyStores`).
public protocol DeviceKeyRevoking: Sendable {
    func revoke(_ request: DeviceKeyRevokeRequest) async throws
}

/// Hook work on a computer over SSH (install, status check): `LiveHookHostOperations` (NR-99b).
public protocol HookHostOperating: Sendable {
    func installHook(hostId: String, resetPairing: Bool, progress: @escaping @Sendable (String) -> Void) async throws
        -> String?
    func checkHook(hostId: String) async throws -> String
}

/// The one seam for device-key removal and Hook work.
public typealias DeviceKeyStoresSeam = DeviceKeyRevoking & HookHostOperating

/// Delete a computer (NR-70 model): end its Live Activity, and revoke its device key through the seam.
@MainActor
public enum DeleteComputerWiring {
    /// The device key a saved computer logs in with, if any.
    nonisolated public static func deviceKeyID(of server: ServerProfile) -> String? {
        guard let id = server.identityKeyId, DeviceKeyID(id) != nil else { return nil }
        return id
    }

    public static func model(
        servers: @escaping @MainActor () -> [ServerProfile], revoker: any DeviceKeyRevoking,
        liveActivity: @escaping @MainActor () -> LiveActivityReference?,
        endLiveActivity: @escaping @MainActor (String) -> Void,
        onRevokeFailure: @escaping @MainActor (DeviceKeySeamError) -> Void
    ) -> DeleteComputerModel {
        func key(_ hostId: String) -> String? {
            servers().first { $0.id == hostId }.flatMap(deviceKeyID(of:))
        }
        return DeleteComputerModel(
            liveActivity: liveActivity,
            hasDeviceKey: { key($0) != nil },
            revoke: { hostId in
                guard let keyId = key(hostId) else { return }
                do {
                    try await revoker.revoke(DeviceKeyRevokeRequest(hostId: hostId, keyId: keyId))
                } catch let error as DeviceKeySeamError {
                    onRevokeFailure(error)
                } catch {
                    onRevokeFailure(.failed(L10n.App.deviceKeyNotRemoved))
                }
            },
            endLiveActivity: endLiveActivity)
    }

    nonisolated public static func notificationsConfigured(
        hostId: String, deviceConfigured: Bool, defaults: DefaultsStore
    ) async -> Bool {
        guard deviceConfigured else { return false }
        if case let .ok(value) = await defaults.read(DefaultsKeys.notificationDaemon.key(hostId)),
           case let .object(dict) = value, !dict.isEmpty {
            return true
        }
        if case let .ok(e2e) = await defaults.read(DefaultsKeys.notificationE2E.key(hostId)),
           !e2e.isEmpty {
            return true
        }
        return false
    }
}

/// Bridges `DeleteComputerViewController`'s `RevocationEntry` to the real device-key revoker (`LiveDeviceKeySeam`).
public final class DeleteComputerRevocationAdapter: RevocationEntry, @unchecked Sendable {
    private let servers: @Sendable () async -> [ServerProfile]
    private let revoker: any DeviceKeyRevoking
    private let onRevokeFailure: @MainActor (DeviceKeySeamError) -> Void

    public init(
        servers: @escaping @Sendable () async -> [ServerProfile],
        revoker: any DeviceKeyRevoking,
        onRevokeFailure: @escaping @MainActor (DeviceKeySeamError) -> Void = { _ in }
    ) {
        self.servers = servers
        self.revoker = revoker
        self.onRevokeFailure = onRevokeFailure
    }

    public func hasDeviceKey(serverID: String) async -> Tri {
        guard let server = await servers().first(where: { $0.id == serverID }) else { return .no }
        return DeleteComputerWiring.deviceKeyID(of: server) == nil ? .no : .yes
    }

    public func revoke(serverID: String) async -> RevocationOutcome {
        guard let server = await servers().first(where: { $0.id == serverID }),
              let keyId = DeleteComputerWiring.deviceKeyID(of: server) else {
            return .nothingToRevoke
        }
        do {
            try await revoker.revoke(DeviceKeyRevokeRequest(hostId: serverID, keyId: keyId))
            return .revoked
        } catch let error as DeviceKeySeamError {
            if error.message.localizedCaseInsensitiveContains("cancelled") {
                return .cancelled
            }
            await onRevokeFailure(error)
            return .unreachable
        } catch {
            await onRevokeFailure(.failed(L10n.App.deviceKeyNotRemoved))
            return .unreachable
        }
    }
}
