import Foundation

/// The launch check for a Live Activity whose host this phone no longer knows (a server deleted while its activity
/// stayed on the Lock Screen): end the activity, then revoke that host's notifications at the relay.
public struct LiveActivityLaunchCheck: Sendable {
    private let bridge: any LiveActivityBridge
    private let revoke: @Sendable (String) async throws -> Void

    public init(bridge: any LiveActivityBridge, revoke: @escaping @Sendable (String) async throws -> Void) {
        self.bridge = bridge
        self.revoke = revoke
    }

    /// The id of the activity it ended, or nil when there was nothing to end.
    @discardableResult
    public func run(knownHosts: Set<String>) async -> String? {
        guard let status = try? await bridge.status(), status.phase != "off",
              let activityId = status.activityId, let hostId = status.hostId, !knownHosts.contains(hostId) else {
            return nil
        }
        try? await bridge.stop(activityId: activityId)
        try? await revoke(hostId)
        return activityId
    }
}
