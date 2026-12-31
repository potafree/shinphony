import Foundation
import Inventory
import ShinNotify
import ShinRouting

/// NR-99c: what pushes tell the app about its agents, kept for the Home rows, and the delivered-notification sweep
/// (B10) that removes Needs you banners the app has since seen answered.
///
/// - `record` takes a push the app saw (shown in front, tapped, or the Live Activity's tap) into the
///   `AgentInventoryStore` (one row per agent session, B7); `views` is what Home merges (`HomePushStatus`).
/// - The sweep runs once the servers are loaded (launch), on every resume, and after the store learned something
///   (coalesced). Before the servers are loaded a request is traced `notify.held` and dropped (port of the Dart
///   AppController wiring, flutter_test/delivered_clear_sweep_test.dart:329).
public final class AppPushStatus: @unchecked Sendable {
    public let store: AgentInventoryStore
    public let sweeper: DeliveredSweeper
    private let lock = NSLock()
    private var ready = false
    private var launched = false
    private var hosts: Set<String> = []
    /// Called on the main queue after the store learned something (Home re-renders).
    public var onChange: (@MainActor () -> Void)?

    public static let noteMax = 160

    public init(
        center: any DeliveredNotificationCentering, trace: any DeliveredSweepTracing = LoggedSweepTrace(),
        activities: @escaping @Sendable () async -> [LiveActivityFact] = { [] },
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        let store = AgentInventoryStore(clock: clock)
        self.store = store
        let box = ReadyBox()
        sweeper = DeliveredSweeper(
            port: CenterDeliveredNotificationsPort(center: center, activities: activities),
            ready: { box.value },
            news: { [box] in
                box.hosts.flatMap { host in
                    newsFromRows(hostId: host, rows: store.viewFor(host, keepEnded: true).conversations)
                        + newsFromEnded(hostId: host, ended: store.endedSessions(host))
                }
            },
            activitySession: { _ in nil }, trace: trace, clock: clock)
        readyBox = box
        store.onLearned = { [weak self] in
            guard let self else { return }
            Task { await self.sweeper.request(.learned) }
            Task { @MainActor [weak self] in self?.onChange?() }
        }
    }

    private let readyBox: ReadyBox

    /// The saved computers are known: forget pushes of removed ones; the first call runs the launch sweep.
    public func serversLoaded(_ ids: Set<String>) async {
        store.retainHosts(ids)
        let first: Bool = lock.withLock {
            hosts = ids
            ready = true
            defer { launched = true }
            return !launched
        }
        readyBox.set(hosts: ids)
        if first {
            await sweeper.request(.launch)
            await sweeper.idle()
        }
    }

    /// The app came back to the front.
    public func resumed() async {
        await sweeper.request(.resume)
        await sweeper.idle()
    }

    /// A push the app saw: its state, its time and its line go to the session's row.
    public func record(_ tap: PushTap, body: String?, question: String? = nil, openedRoute: AgentRouteContext? = nil) {
        guard tap.hasEvent else { return }
        let route = tap.context ?? openedRoute ?? Self.route(fromJSON: tap.contextJSON)
        store.recordPush(tap.hostId, AgentPushInput(tap: tap, route: route, body: body, question: question),
                         planRoute: route)
    }

    /// The panes the Agents rows name for their agent sessions (D12): a tap with no route that names its session
    /// lands there (`RoutingSnapshot.panes`). Port of Dart `tapPaneFor` (lib/src/push_tap_execution.dart:290): the
    /// host's rows including ended sessions (a session that ended and spoke again still ran in that pane), the first
    /// row of the session that names a pane.
    public func routingPanes(_ hostIds: [String]) -> [String: TapPane] {
        var out: [String: TapPane] = [:]
        for host in hostIds {
            for row in store.viewFor(host, keepEnded: true).conversations {
                guard let session = row.agentSession, out[session] == nil, let pane = tapPane(of: row) else { continue }
                out[session] = pane
            }
        }
        return out
    }

    public func views(_ hostIds: [String]) -> [String: AgentHostView] {
        var out: [String: AgentHostView] = [:]
        for id in hostIds { out[id] = store.viewFor(id) }
        return out
    }

    /// The notification's own line (`aps.alert.body`), one line, bounded, no control characters.
    public static func noteLine(_ userInfo: [AnyHashable: Any]) -> String? {
        let aps = userInfo["aps"] as? [String: Any]
        let raw: String?
        if let alert = aps?["alert"] as? [String: Any] {
            raw = alert["body"] as? String
        } else {
            raw = aps?["alert"] as? String
        }
        guard let raw else { return nil }
        let cleaned = String(String.UnicodeScalarView(raw.unicodeScalars.map {
            CharacterSet.controlCharacters.contains($0) ? " " : $0
        })).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(noteMax))
    }

    private static func route(fromJSON json: String?) -> AgentRouteContext? {
        guard let json, let data = json.data(using: .utf8),
              let value = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return AgentRouteContext.fromRoute(value)
    }
}

private final class ReadyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var isReady = false
    private var known: Set<String> = []
    var value: Bool { lock.withLock { isReady } }
    var hosts: Set<String> { lock.withLock { known } }
    func set(hosts: Set<String>) { lock.withLock { known = hosts; isReady = true } }
}

/// Sweep outcomes in the app log (`notify.*`); ShinTrace export is NR-98's.
public struct LoggedSweepTrace: DeliveredSweepTracing {
    public init() {}
    public func record(_ record: SweepTraceRecord) {
        ConnectLog.note("\(record.code) \(record.outcome.rawValue) \(record.data["trigger"].map { "\($0)" } ?? "")")
    }
}
