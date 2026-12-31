import Foundation

/// The launch and resume pass that brings the Live Activity back after an app update (port of
/// lib/src/live_activity_recovery.dart, iter-20261117-2330, TF 166).
///
/// Its steps run one after the other and passes never overlap (LA6): 1. send the current push-to-start token;
/// 2. restore the followed activity when the build changed (LA7); 3. tell the relay when nothing is shown (LA2).
/// The relay client also queues overlapping requests (M86), so a token that changes during a pass goes out after it.
public actor LiveActivityRecovery {
    public nonisolated let startSync: LiveActivityStartSync
    public nonisolated let follow: LiveActivityFollow
    private let record: @Sendable (LiveActivityDiagnostic) -> Void
    private var tail: Task<Void, Never>?

    public init(bridge: any LiveActivityBridge, relay: any LiveActivityRelaying, preferences: any ExtensionPreferences,
                entitled: @escaping @Sendable () -> Bool = { true },
                record: @escaping @Sendable (LiveActivityDiagnostic) -> Void) {
        startSync = LiveActivityStartSync(bridge: bridge, relayFor: { _ in relay }, preferences: preferences)
        follow = LiveActivityFollow(bridge: bridge, relay: relay, preferences: preferences, entitled: entitled)
        self.record = record
    }

    /// Launch and every resume: a launch in the background cannot start an activity, and the next time the user
    /// opens the app is a resume.
    public func run(_ hosts: [LiveActivityHost]) async {
        let startSync = startSync, follow = follow, record = record
        await serial {
            await startSync.sync(hosts)
            let restore = await follow.restore(hosts)
            record(restore.outcome)
            if let report = await startSync.reportNoneShown(hosts) { record(report) }
        }
    }

    /// Native reported a change (a start token arrived after launch): send the token only, in turn with the passes.
    public func syncToken(_ hosts: [LiveActivityHost]) async {
        let startSync = startSync
        await serial { await startSync.sync(hosts) }
    }

    private func serial(_ pass: @escaping @Sendable () async -> Void) async {
        let previous = tail
        let task = Task {
            await previous?.value
            await pass()
        }
        tail = task
        await task.value
    }
}
