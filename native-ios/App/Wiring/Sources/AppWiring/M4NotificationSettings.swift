import Foundation
import SettingsUI
import ShinModels
import ShinNotify

/// Settings ▸ Notifications (NR-68 page) over the relay client and push registration (NR-64) and the NR-99b seam
/// for Hook work on the computer.
@MainActor
public enum NotificationSettingsWiring {
    public static func actions(
        push: AppPushWiring, hooks: any HookHostOperating,
        onOpenSystemSettings: @escaping @Sendable () -> Void, onPopHome: @escaping @Sendable () -> Void,
        copyPairingCode: @escaping @Sendable (String) -> Void, onOtherPairings: @escaping @Sendable (String) -> Void,
        onBuy: @escaping @Sendable () -> Void
    ) -> NotificationSettingsActions {
        let client = push.client
        let registration = push.registration
        return NotificationSettingsActions(
            requestPermission: { (try? await registration.requestRegistration()) ?? false },
            permissionDeniedNow: { await registration.status().authorization == .denied },
            registerDevice: { invite in try await push.enable(invite: invite) },
            pair: { hostId in try await client.pair(hostId) },
            revokeHost: { hostId in try await client.revoke(hostId) },
            disableDevice: { try await client.disable() },
            install: { hostId, reset, progress in try await hooks.installHook(hostId: hostId, resetPairing: reset, progress: progress) },
            checkHost: { hostId in try await hooks.checkHook(hostId: hostId) },
            helperReady: { _ in true },
            onBuy: onBuy, onOpenSystemSettings: onOpenSystemSettings, onPopHome: onPopHome,
            copyPairingCode: copyPairingCode, onOtherPairings: onOtherPairings)
    }

    public static func model(
        servers: [ServerProfile], push: AppPushWiring, hasPro: Bool, actions: NotificationSettingsActions,
        setupTask: NotificationBackgroundSetupTask, autoStart: Bool = false
    ) async -> NotificationSettingsModel {
        let configured = (try? await push.client.configured) ?? false
        let credentials = (try? await push.client.hasCredentials) ?? false
        return NotificationSettingsModel(
            hosts: servers.map { NotificationHostInput(id: $0.id, name: $0.name) },
            freeTier: push.client.freeTier, hasPro: hasPro, requiresInvitation: push.client.requiresInvitation,
            configured: configured, hasCredentials: credentials, autoStart: autoStart, actions: actions,
            setupTask: setupTask)
    }
}
