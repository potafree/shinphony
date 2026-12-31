import Foundation

/// Keeps the relay's push-to-start token current (port of lib/src/live_activity_start_sync.dart).
///
/// iOS ends an app's Live Activities when the app updates, and it may rotate the start token. Recovery needs the
/// current token at the relay, so the sync runs on every launch and resume, not only from the notifications page.
public final class LiveActivityStartSync: Sendable {
    private let bridge: any LiveActivityBridge
    private let relayFor: @Sendable (String) -> any LiveActivityRelaying
    private let preferences: any ExtensionPreferences

    public init(bridge: any LiveActivityBridge, relayFor: @escaping @Sendable (String) -> any LiveActivityRelaying,
                preferences: any ExtensionPreferences) {
        self.bridge = bridge
        self.relayFor = relayFor
        self.preferences = preferences
    }

    private func optedIn(_ hosts: [LiveActivityHost]) async -> [LiveActivityHost] {
        var opted: [LiveActivityHost] = []
        for host in hosts where (try? await preferences.bool(LiveActivityKeys.auto(host.id))) == true {
            opted.append(host)
        }
        return opted
    }

    /// Sends the current start token once per token, for every host whose "Show automatically" is on. True when
    /// something was sent. `status` may be passed by a caller that already asked native (the tile).
    @discardableResult
    public func sync(_ hosts: [LiveActivityHost], status: LiveActivityStatus? = nil) async -> Bool {
        let pending = await optedIn(hosts)
        if pending.isEmpty { return false }
        let live: LiveActivityStatus
        if let status {
            live = status
        } else {
            guard let read = try? await bridge.status() else { return false }
            live = read
        }
        guard live.supported, let token = live.startToken else { return false }
        if (try? await preferences.sentStartToken()) == token { return false }
        var sent = 0
        for host in pending {
            do {
                try await relayFor(host.id).setAutoLiveActivity(
                    hostId: host.id, enabled: true, hostName: host.name, startToken: token)
                sent += 1
            } catch {
                continue
            }
        }
        if sent == pending.count { try? await preferences.set(token, for: LiveActivityKeys.sentToken) }
        return sent > 0
    }

    /// Tells the relay that this phone shows no Live Activity, so the row it kept for one that an app update ended
    /// no longer blocks push-to-start (LA2). Native is asked right before the request, so an activity started
    /// meanwhile is never reported as gone. Nil when nothing was sent.
    public func reportNoneShown(_ hosts: [LiveActivityHost]) async -> LiveActivityDiagnostic? {
        guard let first = await optedIn(hosts).first, let live = try? await bridge.status() else { return nil }
        guard live.supported, live.enabled, live.phase == "off" else { return nil }
        do {
            try await relayFor(first.id).reportNoActivityShown()
        } catch {
            return .relayClearFailed
        }
        return .relayCleared
    }
}
