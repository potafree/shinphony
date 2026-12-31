import ShinNotify

/// The relay calls the Live Activity flows make. `TaskNotificationClient` queues overlapping calls (M86), so a
/// token sync and a restore on one client never refuse each other.
public protocol LiveActivityRelaying: Sendable {
    /// The lane's relay path prefix, bound into the activity with its ticket.
    var pathPrefix: String { get }
    func beginLiveActivity(hostId: String, activityId: String) async throws -> String
    func endLiveActivity(_ activityId: String) async throws
    func setAutoLiveActivity(hostId: String, enabled: Bool, hostName: String?, startToken: String?) async throws
    func reportNoActivityShown() async throws
}

extension TaskNotificationClient: LiveActivityRelaying {
    public var pathPrefix: String { lane.pathPrefix }
}
