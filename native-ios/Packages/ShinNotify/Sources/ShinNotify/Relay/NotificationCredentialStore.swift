import Foundation
import ShinStore

/// Where the relay owner credential (K4) lives. `pending:<owner>` marks a registration the relay has not confirmed.
public protocol NotificationCredentialStore: Sendable {
    func read() async throws -> String?
    func write(_ owner: String) async throws
    func delete() async throws
}

/// K4 in the keychain through ShinStore, under the Flutter build's account for `lane`
/// (`shinphony.taskNotifications.<lane>.owner.v1`, this device only).
public struct KeychainNotificationCredentialStore: NotificationCredentialStore {
    public let lane: NotificationLane
    private let keychain: KeychainStore

    public init(keychain: KeychainStore, lane: NotificationLane) {
        self.keychain = keychain
        self.lane = lane
    }

    private var key: KeychainKey<String> { KeychainKeys.notificationOwner(lane: lane.rawValue) }

    /// An item that is not UTF-8 reads as an unusable credential: present (cleanup stays offered), never configured.
    public func read() async throws -> String? {
        switch try await keychain.read(key) {
        case let .ok(value): return value
        case .unreadable: return ""
        case .absent: return nil
        }
    }

    public func write(_ owner: String) async throws {
        try await keychain.write(owner, to: key)
    }

    /// Only the client's disable and failed-registration cleanup delete K4: explicit user actions.
    public func delete() async throws {
        try await keychain.deleteOnUserRequest(key)
    }
}
