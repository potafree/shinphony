import Foundation
import ShinL10n
import ShinPairing

/// A Live Activity following one computer (NR-59's revoke flow): deleting
/// that computer ends only its own activity.
public struct LiveActivityReference: Equatable, Sendable {
    public let activityId: String
    public let hostId: String
    public init(activityId: String, hostId: String) {
        self.activityId = activityId
        self.hostId = hostId
    }
}

/// Deleting a computer with a device key revokes that key and ends a Live
/// Activity that follows it; other hosts' activities are left alone.
@MainActor
public final class DeleteComputerModel {
    private let liveActivity: @MainActor () -> LiveActivityReference?
    private let hasDeviceKey: @MainActor (String) -> Bool
    private let revoke: @MainActor (String) async -> Void
    private let endLiveActivity: @MainActor (String) -> Void

    public init(
        liveActivity: @escaping @MainActor () -> LiveActivityReference?,
        hasDeviceKey: @escaping @MainActor (String) -> Bool,
        revoke: @escaping @MainActor (String) async -> Void,
        endLiveActivity: @escaping @MainActor (String) -> Void
    ) {
        self.liveActivity = liveActivity
        self.hasDeviceKey = hasDeviceKey
        self.revoke = revoke
        self.endLiveActivity = endLiveActivity
    }

    public func delete(hostId: String) async {
        if let live = liveActivity(), live.hostId == hostId {
            endLiveActivity(live.activityId)
        }
        if hasDeviceKey(hostId) {
            await revoke(hostId)
        }
    }
}

/// The read-only security (cleanup) summary of one computer, bound to its
/// target: a stale read for a previous target can never replace the
/// current summary, and an unchanged target starts no second passive read.
public struct HostSecuritySummary: Equatable, Sendable {
    public let title: String
    public let status: String
    public init(title: String, status: String) {
        self.title = title
        self.status = status
    }
}

@MainActor
public final class TargetBoundSecuritySummary {
    public private(set) var target: String?
    public private(set) var summary: HostSecuritySummary?
    private var generation = 0
    private var activeGeneration: Int?

    public init() {}

    public func retarget(_ target: String) {
        if target != self.target {
            generation += 1
            activeGeneration = nil
            summary = nil
        }
        self.target = target
    }

    public func beginLoad(for target: String) -> Int {
        if self.target != target { retarget(target) }
        if activeGeneration == nil {
            generation += 1
            activeGeneration = generation
        }
        return generation
    }

    public func completeLoad(generation: Int, for target: String, summary: HostSecuritySummary?) {
        guard target == self.target, generation == self.generation,
              activeGeneration == generation else { return }
        activeGeneration = nil
        self.summary = summary
    }

    /// Cleanup status from the device-key record bound to its target:
    /// reachable without biometrics, and bound to the exact host.
    public static func boundSummary(targetMatches: Bool, phaseRevoked: Bool, supported: Bool) -> HostSecuritySummary {
        if !targetMatches {
            return HostSecuritySummary(title: L10n.Settings.Security.sshLogin, status: L10n.Settings.Security.notSupported)
        }
        if phaseRevoked {
            return HostSecuritySummary(title: L10n.Settings.Security.sshLogin, status: L10n.Settings.Security.cleanupPending)
        }
        return HostSecuritySummary(title: L10n.Settings.Security.sshLogin, status: supported ? L10n.Settings.Security.ready : L10n.Settings.Security.notSetUp)
    }
}

/// The sessions row's access policy: all users can choose a multiplexer or open connection settings directly.
@MainActor
public final class HostSessionsPolicyModel {
    public let allowsMultiplexers: Bool
    private let onChoose: @MainActor () -> Void
    private let onConnection: @MainActor () -> Void

    public init(
        allowsMultiplexers: Bool = true,
        onChoose: @escaping @MainActor () -> Void,
        onConnection: @escaping @MainActor () -> Void
    ) {
        self.allowsMultiplexers = allowsMultiplexers
        self.onChoose = onChoose
        self.onConnection = onConnection
    }

    public func activateMain() {
        onChoose()
    }

    public func activateConnection() {
        onConnection()
    }
}

/// A saved computer as the per-computer settings page resolves it
/// (NR-98 → NR-70): every action runs against the current saved profile,
/// and a removed host shows no actions at all.
public struct SavedComputerRef: Equatable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public enum PerComputerAction: String, CaseIterable, Sendable {
    case connection, sshLogin, notifications, hook, sessions
}

@MainActor
public final class PerComputerSettingsModel {
    public static var removedTitle: String { L10n.Settings.Security.hostRemoved }
    public let hostId: String
    private let resolve: @MainActor () -> SavedComputerRef?
    private let onAction: @MainActor (PerComputerAction, SavedComputerRef) -> Void

    public init(
        hostId: String,
        resolve: @escaping @MainActor () -> SavedComputerRef?,
        onAction: @escaping @MainActor (PerComputerAction, SavedComputerRef) -> Void
    ) {
        self.hostId = hostId
        self.resolve = resolve
        self.onAction = onAction
    }

    public var current: SavedComputerRef? {
        guard let ref = resolve(), ref.id == hostId else { return nil }
        return ref
    }

    public var isRemoved: Bool { current == nil }
    public var displayedName: String { current?.name ?? Self.removedTitle }

    public func activate(_ action: PerComputerAction) {
        guard let ref = current else { return }
        onAction(action, ref)
    }
}

/// Phone settings (NR-70): read-only. It never requests notification
/// permission or registration; the permission row opens system settings,
/// a host row navigates to that exact host, and an empty list explains
/// the next step.
public struct PhoneHostRef: Equatable, Sendable {
    public let id: String
    public let name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

@MainActor
public final class PhoneSettingsModel {
    public let hosts: [PhoneHostRef]
    public let permissionText: String
    public var isEmpty: Bool { hosts.isEmpty }
    public static var emptyText: String { L10n.Settings.Security.addHostFirst }
    public var emptyText: String { Self.emptyText }

    private let onSystemSettings: @MainActor () -> Void
    private let onHost: @MainActor (String) -> Void

    public init(
        hosts: [PhoneHostRef],
        permissionText: String,
        onSystemSettings: @escaping @MainActor () -> Void,
        onHost: @escaping @MainActor (String) -> Void
    ) {
        self.hosts = hosts
        self.permissionText = permissionText
        self.onSystemSettings = onSystemSettings
        self.onHost = onHost
    }

    public func tapPermission() {
        onSystemSettings()
    }

    public func tapHost(id: String) {
        guard hosts.contains(where: { $0.id == id }) else { return }
        onHost(id)
    }
}
