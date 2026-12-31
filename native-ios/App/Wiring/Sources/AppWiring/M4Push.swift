import Foundation
import ShinNotify

/// The bundle and lane a build registers for push with (NR-64, NR-95): the relay pushes on the bundle's APNs topic.
public struct AppNotifyConfig: Equatable, Sendable {
    public let bundleIdentifier: String
    public let lane: NotificationLane

    public init(bundleIdentifier: String, lane: NotificationLane) {
        self.bundleIdentifier = bundleIdentifier
        self.lane = lane
    }

    public enum Problem: Error, Equatable { case noBundleIdentifier }

    /// From the running build's Info.plist values: the bundle id and `ShinNotificationLane`.
    public static func fromInfo(bundleIdentifier: String?, laneValue: Any?, isDebug: Bool) throws -> AppNotifyConfig {
        guard let bundleIdentifier, !bundleIdentifier.isEmpty else { throw Problem.noBundleIdentifier }
        return AppNotifyConfig(
            bundleIdentifier: bundleIdentifier, lane: try NotificationLane.resolve(infoValue: laneValue, isDebug: isDebug))
    }
}

/// APNs registration and the relay client, wired together: the app delegate's token callbacks go to
/// `registration`; a token that changes for an existing registration refreshes the relay (`PUT /v1/device`);
/// the Settings ▸ Notifications enable path registers the current token with the build's bundle.
public final class AppPushWiring: Sendable {
    public let config: AppNotifyConfig
    public let client: TaskNotificationClient
    public let registration: PushRegistration

    public enum Problem: Error, Equatable { case noDeviceToken }

    public init(
        config: AppNotifyConfig, platform: (any PushPlatform)?, store: any NotificationCredentialStore,
        transport: any RelayTransport, hasPro: @escaping @Sendable () -> Bool,
        purchaseProof: @escaping @Sendable () async throws -> String,
        log: (@Sendable (String) -> Void)? = nil
    ) {
        self.config = config
        let client = TaskNotificationClient(
            lane: config.lane, hasPro: hasPro, purchaseProof: purchaseProof, store: store, transport: transport,
            log: log, bundleIdentifier: config.bundleIdentifier)
        self.client = client
        registration = PushRegistration(platform: platform, tokenChanged: { token in
            _ = try? await client.refreshToken(token)
        })
    }

    /// Registers this device with the relay using the token APNs gave; throws when there is no token yet.
    public func enable(invite: String) async throws {
        guard let token = await registration.status().deviceToken else { throw Problem.noDeviceToken }
        try await client.enable(deviceToken: token, invite: invite)
    }
}
