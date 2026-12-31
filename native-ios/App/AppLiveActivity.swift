import ActivityKit
import AppWiring
import Foundation
import Security
import ShinExtensions
import ShinNotify
import ShinShared
import ShinStore
import UIKit

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The ActivityKit side of the Live Activity (NR-66 `LiveActivityBridge`), ported from the Flutter build's
/// `ios/Runner/TaskActivityManager.swift` without its method channel and capture fixtures: one followed activity,
/// its relay binding (ticket + lane prefix) in this app's Keychain, token registration in three bounded attempts,
/// push-to-start tokens, and the tap link resolved from the activity's own state (never from the URL alone).
@MainActor
final class AppLiveActivityBridge {
    private struct Binding: Codable { var id: String; var ticket: String; var prefix: String }
    private let service = KeychainKeys.activityService(
        bundleIdentifier: Bundle.main.bundleIdentifier ?? KeychainAccessGroups.defaultSuffix)
    private var observers: [String: Task<Void, Never>] = [:]
    private var stateObservers: [String: Task<Void, Never>] = [:]
    private var registrations: [String: Task<Void, Never>] = [:]
    private var synced: Set<String> = []
    private var failed: Set<String> = []
    private var startToken: String?
    private var updates: Task<Void, Never>?
    private var startTokens: Task<Void, Never>?
    private var latestPulsesByHost: [String: WidgetPulseSnapshot] = [:]
    private var latestPrivateMode: Bool = false
    private var latestSyncNow: Date?
    private var lastSyncedBoard: [String: LiveActivityBoardSnapshot] = [:]
    private var lastSyncedAt: [String: Int] = [:]
    private var updateTasks: [String: Task<Void, Never>] = [:]
    private var lastSubmittedState: [String: TaskActivityAttributes.ContentState] = [:]
    private let delegate = NoRedirects()
    private let relayBase: URL
    private lazy var session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 10
        config.timeoutIntervalForResource = 12
        config.httpShouldSetCookies = false
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }()
    /// A start token arrived or an activity changed: the app syncs the relay.
    var onChange: (() -> Void)?

    init() {
        relayBase = RelayConfiguration.relayBaseURL(
            infoValue: Bundle.main.object(forInfoDictionaryKey: RelayConfiguration.infoKey))
        for activity in Activity<TaskActivityAttributes>.activities { adopt(activity) }
        updates = Task { [weak self] in
            for await activity in Activity<TaskActivityAttributes>.activityUpdates {
                guard !Task.isCancelled else { return }
                self?.adopt(activity)
            }
        }
        if #available(iOS 17.2, *) {
            startTokens = Task { [weak self] in
                for await data in Activity<TaskActivityAttributes>.pushToStartTokenUpdates {
                    guard !Task.isCancelled else { return }
                    self?.startToken = data.map { String(format: "%02x", $0) }.joined()
                    self?.onChange?()
                }
            }
        }
    }

    private var current: Activity<TaskActivityAttributes>? {
        Activity<TaskActivityAttributes>.activities.first { [.active, .stale].contains($0.activityState) }
    }

    func status() -> LiveActivityStatus {
        let activity = current
        var pushToStart = false
        if #available(iOS 17.2, *) { pushToStart = true }
        let phase: String
        if let id = activity?.id {
            phase = synced.contains(id) ? "ready" : failed.contains(id) ? "failed" : "starting"
        } else {
            phase = "off"
        }
        return LiveActivityStatus(
            supported: true, enabled: ActivityAuthorizationInfo().areActivitiesEnabled, activityId: activity?.id,
            hostId: activity?.attributes.hostId, phase: phase, pushToStart: pushToStart, startToken: startToken,
            build: (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "")
    }

    enum Failure: Error { case unavailable, alreadyFollowing }

    func start(hostId: String, name: String) throws -> String {
        guard TaskActivityShared.validID(hostId), !name.isEmpty, name.utf8.count <= 320,
              ActivityAuthorizationInfo().areActivitiesEnabled else { throw Failure.unavailable }
        guard current == nil else { throw Failure.alreadyFollowing }
        let nowDate = Date()
        let now = Int(nowDate.timeIntervalSince1970)
        let state: TaskActivityAttributes.ContentState
        var seededBoard: LiveActivityBoardSnapshot?
        if let pulse = latestPulsesByHost[hostId],
           LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: pulse.updatedAt, now: now)
        {
            let effectivePulse = Self.privacyAdjustedPulse(pulse, forcePrivateMode: latestPrivateMode)
            let board = LiveActivityLocalBoard.build(forHostId: hostId, from: effectivePulse)
            if board.status != "waiting" || board.totalCount > 0 {
                state = Self.contentState(from: board, existing: nil, privateMode: effectivePulse.privateMode)
                seededBoard = board
            } else {
                state = TaskActivityAttributes.ContentState(status: "waiting", updatedAt: now)
            }
        } else {
            state = TaskActivityAttributes.ContentState(status: "waiting", updatedAt: now)
        }
        let activity = try Activity.request(
            attributes: TaskActivityAttributes(hostId: hostId, hostName: name),
            content: ActivityContent(
                state: state,
                staleDate: nowDate.addingTimeInterval(TaskActivityAttributes.staleInterval),
                relevanceScore: state.relevanceScore),
            pushType: .token)
        if let seededBoard {
            lastSyncedBoard[activity.id] = seededBoard
            lastSyncedAt[activity.id] = now
            lastSubmittedState[activity.id] = state
        }
        observe(activity)
        return activity.id
    }

    /// Event-driven local sync from per-host un-starved `WidgetPulseSnapshot`s
    /// (0 timers, 0 network polls, 100% on-device IPC).
    func syncLocalPulses(
        _ pulsesByHost: [String: WidgetPulseSnapshot],
        privateMode: Bool,
        now: Date = Date(),
        force: Bool = false
    ) {
        let effectivePrivateMode = privateMode || PrivateNotificationShared.preview() == "none"
        latestPulsesByHost = pulsesByHost
        latestPrivateMode = effectivePrivateMode
        latestSyncNow = now
        guard let activity = current else { return }

        let hostId = activity.attributes.hostId
        let nowSeconds = Int(now.timeIntervalSince1970)
        let rawPulse = pulsesByHost[hostId]
            ?? WidgetPulseSnapshot(updatedAt: nowSeconds, privateMode: effectivePrivateMode)
        let effectiveSnapshot = Self.privacyAdjustedPulse(rawPulse, forcePrivateMode: effectivePrivateMode)

        let existing = Self.effectiveExistingState(
            activityState: activity.content.state,
            lastSubmitted: lastSubmittedState[activity.id]
        )
        let previousItemIDs = (existing.items ?? []).map(\.id)
        let board = LiveActivityLocalBoard.build(
            forHostId: hostId,
            from: effectiveSnapshot,
            previousItemIDs: previousItemIDs
        )
        let boardNow = effectiveSnapshot.updatedAt
        let mustScrubPlaintext = effectiveSnapshot.privateMode && Self.hasPlaintext(existing)

        if !mustScrubPlaintext {
            if LiveActivityLocalBoard.shouldSkipRegressionToWaiting(
                existingStatus: existing.status,
                existingUpdatedAt: existing.updatedAt,
                local: board
            ) {
                return
            }
            guard LiveActivityLocalBoard.shouldApplyUpdate(
                previous: lastSyncedBoard[activity.id],
                next: board,
                lastAppliedAt: lastSyncedAt[activity.id],
                now: boardNow,
                force: force
            ) else { return }
        }

        let merged = Self.contentState(from: board, existing: existing, privateMode: effectiveSnapshot.privateMode)
        lastSyncedBoard[activity.id] = board
        lastSyncedAt[activity.id] = boardNow
        lastSubmittedState[activity.id] = merged

        let previousTask = updateTasks[activity.id]
        let content = ActivityContent(
            state: merged,
            staleDate: now.addingTimeInterval(TaskActivityAttributes.staleInterval),
            relevanceScore: merged.relevanceScore
        )
        updateTasks[activity.id] = Task {
            await previousTask?.value
            guard !Task.isCancelled else { return }
            await activity.update(content)
        }
    }

    func bind(activityId: String, ticket: String, prefix: String) throws {
        guard let activity = current, activity.id == activityId,
              ticket.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              ["", "/testflight", "/production"].contains(prefix) else { throw Failure.unavailable }
        try save(Binding(id: activity.id, ticket: ticket, prefix: prefix))
        if let token = activity.pushToken { register(activity, token: token) }
    }

    func stop(activityId: String) async {
        for activity in Activity<TaskActivityAttributes>.activities where activity.id == activityId {
            await activity.end(nil, dismissalPolicy: .immediate)
            cleanup(activityId)
        }
    }

    /// `shinphony://activity?host=…[&answer=n]`: the tap the host's activity stands for, from its current state.
    func tap(hostId: String, answer: Int?) -> [String: Any]? {
        guard TaskActivityShared.validID(hostId),
              let activity = Activity<TaskActivityAttributes>.activities.first(where: { $0.attributes.hostId == hostId })
        else { return nil }
        let state = activity.content.state
        var tap = TaskActivityShared.payload(
            host: hostId, status: state.status, category: state.category, eventId: state.eventId,
            updatedAt: state.updatedAt, contextJSON: state.contextJSON, hostRef: state.hostRef,
            route: state.route.map { (v: $0.v, epk: $0.epk, n: $0.n, ct: $0.ct) },
            project: state.project, title: state.title, summary: state.summary, agent: state.agent)
        if state.category == "question", state.allowsQuickAnswer, let answer, answer >= 1,
           answer <= state.questionOptions.count {
            tap["answer"] = answer
        }
        return tap
    }

    private func observe(_ activity: Activity<TaskActivityAttributes>) {
        let id = activity.id
        guard observers[id] == nil else { return }
        observers[id] = Task { [weak self] in
            for await token in activity.pushTokenUpdates {
                guard !Task.isCancelled else { return }
                self?.register(activity, token: token)
            }
        }
        stateObservers[id] = Task { [weak self] in
            for await state in activity.activityStateUpdates where state == .ended || state == .dismissed {
                if let binding = self?.load(id) { self?.reportEnded(binding) }
                self?.cleanup(id)
                return
            }
        }
        if let token = activity.pushToken { register(activity, token: token) }
    }

    private func adopt(_ activity: Activity<TaskActivityAttributes>) {
        if [.ended, .dismissed].contains(activity.activityState) {
            if let binding = load(activity.id) { reportEnded(binding) }
            cleanup(activity.id)
            return
        }
        if load(activity.id) == nil, let ticket = activity.attributes.ticket,
           ticket.range(of: "^[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
           TaskActivityShared.validID(activity.attributes.hostId) {
            let prefix = activity.attributes.prefix ?? ""
            guard ["", "/testflight", "/production"].contains(prefix) else { return }
            try? save(Binding(id: activity.id, ticket: ticket, prefix: prefix))
            Task { [weak self] in
                for old in Activity<TaskActivityAttributes>.activities where old.id != activity.id {
                    await old.end(nil, dismissalPolicy: .immediate)
                }
                self?.observe(activity)
                self?.onChange?()
                if let self, self.latestSyncNow != nil {
                    self.syncLocalPulses(
                        self.latestPulsesByHost,
                        privateMode: self.latestPrivateMode,
                        now: Date()
                    )
                }
            }
            return
        }
        observe(activity)
        onChange?()
        if latestSyncNow != nil {
            syncLocalPulses(latestPulsesByHost, privateMode: latestPrivateMode, now: Date())
        }
    }

    private func reportEnded(_ binding: Binding) {
        var request = URLRequest(url: relayURL(binding.prefix, "/v1/live-activity"))
        request.httpMethod = "DELETE"
        request.setValue("Bearer \(binding.ticket)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: ["activityId": binding.id])
        session.dataTask(with: request).resume()
    }

    private func register(_ activity: Activity<TaskActivityAttributes>, token: Data) {
        let id = activity.id
        guard let binding = load(id), current?.id == id else { return }
        registrations[id]?.cancel()
        synced.remove(id)
        failed.remove(id)
        let hex = token.map { String(format: "%02x", $0) }.joined()
        registrations[id] = Task { [weak self] in
            guard let self else { return }
            for attempt in 0..<3 {
                do {
                    if attempt > 0 { try await Task.sleep(for: .seconds(attempt * 2)) }
                    guard current?.id == id, load(id)?.ticket == binding.ticket else { return }
                    var request = URLRequest(url: relayURL(binding.prefix, "/v1/live-activity/token"))
                    request.httpMethod = "PUT"
                    request.setValue("Bearer \(binding.ticket)", forHTTPHeaderField: "Authorization")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.httpBody = try JSONSerialization.data(withJSONObject: ["activityId": id, "pushToken": hex])
                    let (_, response) = try await session.data(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode
                    if status == 200 {
                        failed.remove(id)
                        synced.insert(id)
                        onChange?()
                        return
                    }
                    if let status, [401, 403, 404, 409].contains(status) { break }
                } catch is CancellationError {
                    return
                } catch {
                    if Task.isCancelled { return }
                }
            }
            guard !Task.isCancelled, current?.id == id else { return }
            failed.insert(id)
            onChange?()
        }
    }

    private func relayURL(_ prefix: String, _ path: String) -> URL {
        var base = relayBase.absoluteString
        while base.hasSuffix("/") { base.removeLast() }
        return URL(string: base + prefix + path)!
    }

    private func cleanup(_ id: String) {
        observers.removeValue(forKey: id)?.cancel()
        stateObservers.removeValue(forKey: id)?.cancel()
        registrations.removeValue(forKey: id)?.cancel()
        updateTasks.removeValue(forKey: id)?.cancel()
        synced.remove(id)
        failed.remove(id)
        lastSyncedBoard.removeValue(forKey: id)
        lastSyncedAt.removeValue(forKey: id)
        lastSubmittedState.removeValue(forKey: id)
        SecItemDelete(query(id) as CFDictionary)
        onChange?()
    }

    private static func effectiveExistingState(
        activityState: TaskActivityAttributes.ContentState,
        lastSubmitted: TaskActivityAttributes.ContentState?
    ) -> TaskActivityAttributes.ContentState {
        if let lastSubmitted, lastSubmitted.updatedAt >= activityState.updatedAt {
            return lastSubmitted
        }
        return activityState
    }

    private static func privacyAdjustedPulse(
        _ snapshot: WidgetPulseSnapshot,
        forcePrivateMode: Bool = false
    ) -> WidgetPulseSnapshot {
        let shouldBePrivate = snapshot.privateMode
            || forcePrivateMode
            || PrivateNotificationShared.preview() == "none"
        guard shouldBePrivate else { return snapshot }
        var adjusted = snapshot
        adjusted.privateMode = true
        adjusted.items = []
        return adjusted
    }

    private static func hasPlaintext(_ state: TaskActivityAttributes.ContentState) -> Bool {
        !state.title.isEmpty
            || !state.summary.isEmpty
            || !state.agent.isEmpty
            || !state.project.isEmpty
            || !(state.lines ?? []).isEmpty
            || !(state.items ?? []).isEmpty
    }

    private static func contentState(
        from board: LiveActivityBoardSnapshot,
        existing: TaskActivityAttributes.ContentState?,
        privateMode: Bool
    ) -> TaskActivityAttributes.ContentState {
        let counts = TaskActivityAttributes.ContentState.SessionCounts(
            working: board.counts.working,
            attention: board.counts.attention,
            failed: board.counts.failed,
            completed: board.counts.completed
        )

        if privateMode {
            return TaskActivityAttributes.ContentState(
                status: board.status,
                category: nil,
                agent: "",
                title: "",
                summary: "",
                project: "",
                updatedAt: board.updatedAt,
                eventId: existing?.eventId ?? "",
                contextJSON: existing?.contextJSON ?? "",
                hostRef: existing?.hostRef,
                lines: nil,
                route: existing?.route,
                counts: counts,
                items: nil,
                totalCount: board.totalCount
            )
        }

        if let existing, LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: existing.category,
            existingUpdatedAt: existing.updatedAt,
            localUpdatedAt: board.updatedAt
        ) {
            var preserved = existing
            if board.totalCount > 0 {
                let mergedCounts = LiveActivityLocalBoard.preservedRemotePromptCounts(
                    preservedStatus: preserved.status,
                    board: board
                )
                preserved.counts = TaskActivityAttributes.ContentState.SessionCounts(
                    working: mergedCounts.counts.working,
                    attention: mergedCounts.counts.attention,
                    failed: mergedCounts.counts.failed,
                    completed: mergedCounts.counts.completed
                )
                preserved.totalCount = mergedCounts.totalCount
            }
            return preserved
        }

        let items: [TaskActivityAttributes.ContentState.SessionItem]? = board.items.isEmpty
            ? nil
            : board.items.map {
                TaskActivityAttributes.ContentState.SessionItem(
                    id: $0.id,
                    status: $0.status,
                    agent: $0.agent,
                    title: $0.title,
                    project: $0.project,
                    updatedAt: $0.updatedAt
                )
            }

        return TaskActivityAttributes.ContentState(
            status: board.status,
            category: nil,
            agent: board.agent,
            title: board.title,
            summary: "",
            project: board.project,
            updatedAt: board.updatedAt,
            eventId: existing?.eventId ?? "",
            contextJSON: existing?.contextJSON ?? "",
            hostRef: existing?.hostRef,
            lines: nil,
            route: existing?.route,
            counts: counts,
            items: items,
            totalCount: board.totalCount
        )
    }

    private func query(_ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id]
    }

    private func save(_ binding: Binding) throws {
        var item = query(binding.id)
        SecItemDelete(item as CFDictionary)
        item[kSecValueData as String] = try JSONEncoder().encode(binding)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw Failure.unavailable }
    }

    private func load(_ id: String) -> Binding? {
        var item = query(id)
        item[kSecReturnData as String] = true
        var data: CFTypeRef?
        guard SecItemCopyMatching(item as CFDictionary, &data) == errSecSuccess, let data = data as? Data else { return nil }
        return try? JSONDecoder().decode(Binding.self, from: data)
    }
}

/// `LiveActivityBridge` for the NR-66 flows: hops to the main actor where ActivityKit's activity list lives.
final class AppLiveActivityPort: LiveActivityBridge, @unchecked Sendable {
    let bridge: AppLiveActivityBridge

    @MainActor init(bridge: AppLiveActivityBridge) {
        self.bridge = bridge
    }

    func status() async throws -> LiveActivityStatus { await MainActor.run { bridge.status() } }
    func start(hostId: String, name: String) async throws -> String {
        try await MainActor.run { try bridge.start(hostId: hostId, name: name) }
    }
    func bind(activityId: String, ticket: String, prefix: String) async throws {
        try await MainActor.run { try bridge.bind(activityId: activityId, ticket: ticket, prefix: prefix) }
    }
    func stop(activityId: String) async throws { await bridge.stop(activityId: activityId) }
}
