import Foundation

/// The one follow flow: start the activity, register it with the relay, bind the ticket. The notifications tile
/// and the launch-time restore share it (port of lib/src/live_activity_follow.dart).
///
/// iOS ends an app's Live Activities when the app updates, and a private pairing with Live Activity lines off never
/// gives the relay the session state push-to-start needs. So the phone remembers what the user followed, with the
/// build that followed it, and restores that activity once after an update (TF 152, round-01 review P1-1).
public final class LiveActivityFollow: Sendable {
    private let bridge: any LiveActivityBridge
    private let relay: any LiveActivityRelaying
    private let preferences: any ExtensionPreferences
    private let entitled: @Sendable () -> Bool

    /// `entitled` is the Pro check made before a restore starts anything (the relay checks again).
    public init(bridge: any LiveActivityBridge, relay: any LiveActivityRelaying, preferences: any ExtensionPreferences,
                entitled: @escaping @Sendable () -> Bool = { true }) {
        self.bridge = bridge
        self.relay = relay
        self.preferences = preferences
        self.entitled = entitled
    }

    /// Start following `host` and remember it. Returns the activity id. `build` is the build this process runs.
    /// A failure stops whatever was created and leaves nothing followed.
    @discardableResult
    public func follow(_ host: LiveActivityHost, build: String) async throws -> String {
        let created = try await bridge.start(hostId: host.id, name: host.name)
        do {
            let ticket = try await relay.beginLiveActivity(hostId: host.id, activityId: created)
            try await bridge.bind(activityId: created, ticket: ticket, prefix: relay.pathPrefix)
        } catch {
            try? await bridge.stop(activityId: created)
            try? await relay.endLiveActivity(created)
            throw error
        }
        await remember(host, build: build)
        return created
    }

    /// Stop following `activityId` and forget it. The local stop must succeed; an unreachable relay is not worth an
    /// error (its binding expires).
    public func stop(_ activityId: String) async throws {
        try await bridge.stop(activityId: activityId)
        try? await relay.endLiveActivity(activityId)
        await forget()
    }

    public func remember(_ host: LiveActivityHost, build: String) async {
        let record: [String: String] = ["hostId": host.id, "appBuild": build]
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return }
        try? await preferences.set(text, for: LiveActivityKeys.followed)
    }

    public func forget() async {
        try? await preferences.remove(LiveActivityKeys.followed)
    }

    /// Forget only when `hostId` is the followed host (a deleted server).
    public func forgetIfFollowing(_ hostId: String) async {
        if await followed()?.hostId == hostId { await forget() }
    }

    /// The followed host and the build that followed it, when there is a well-formed record.
    public func followed() async -> (hostId: String, build: String)? {
        guard let raw = try? await preferences.followedRecord(),
              let object = try? JSONSerialization.jsonObject(with: Data(raw.utf8)) as? [String: Any],
              let hostId = object["hostId"] as? String, let build = object["appBuild"] as? String,
              hostId.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil else { return nil }
        return (hostId, build)
    }

    /// Bring back the activity the user had followed when an app update ended it. `hosts` are the paired hosts.
    public func restoreIfUpdated(_ hosts: [LiveActivityHost]) async -> LiveActivityHost? {
        await restore(hosts).host
    }

    /// `restoreIfUpdated` with the reason it did or did not restore, for the support summary (LA5).
    ///
    /// Only a changed build restores: with the same build the user may have ended the activity on purpose. An
    /// activity already shown is left alone, and so is a host that no longer exists (its record is dropped).
    public func restore(_ hosts: [LiveActivityHost]) async -> (host: LiveActivityHost?, outcome: LiveActivityDiagnostic) {
        guard let followed = await followed() else { return (nil, .restoreNoRecord) }
        guard let host = hosts.first(where: { $0.id == followed.hostId }) else {
            await forget()
            return (nil, .restoreHostGone)
        }
        let status: LiveActivityStatus
        do {
            status = try await bridge.status()
        } catch {
            return (nil, .restoreStatusFailed)
        }
        if status.build.isEmpty || !status.supported || !status.enabled { return (nil, .restoreUnavailable) }
        if status.phase != "off" { return (nil, .restoreShowing) }
        if followed.build == status.build { return (nil, .restoreSameBuild) }
        guard entitled() else { return (nil, .restoreFailed) }
        do {
            try await follow(host, build: status.build)
        } catch {
            return (nil, .restoreFailed)
        }
        return (host, .restored)
    }
}
