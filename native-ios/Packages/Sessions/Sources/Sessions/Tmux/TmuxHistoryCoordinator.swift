import Foundation

/// One pane's local-history cache, as of its last sync. It survives live
/// output: output only makes it stale (the pill's dot says so) until the next
/// refresh.
public struct TmuxHistoryCacheEntry: Equatable, Sendable {
    public var snapshot: TmuxHistorySnapshot
    public var cols: Int
    public var rows: Int
    public var statusContext: TmuxStatusContext?
    /// The live terminal's change counter when the sync started.
    public var generation: Int

    public init(
        snapshot: TmuxHistorySnapshot, cols: Int, rows: Int,
        statusContext: TmuxStatusContext?, generation: Int
    ) {
        self.snapshot = snapshot
        self.cols = cols
        self.rows = rows
        self.statusContext = statusContext
        self.generation = generation
    }
}

/// The open history view's state. The caller owns the terminal model and the
/// scroll controller; this only says what the snapshot is and how it changed.
public struct TmuxHistoryMode: Equatable, Sendable {
    public var snapshot: TmuxHistorySnapshot
    public var cols: Int
    public var rows: Int
    public var statusContext: TmuxStatusContext?
    public var newOutput: Bool
    public var fetching: Bool

    public init(
        snapshot: TmuxHistorySnapshot, cols: Int, rows: Int,
        statusContext: TmuxStatusContext?, newOutput: Bool = false,
        fetching: Bool = false
    ) {
        self.snapshot = snapshot
        self.cols = cols
        self.rows = rows
        self.statusContext = statusContext
        self.newOutput = newOutput
        self.fetching = fetching
    }

    public var hasMore: Bool { snapshot.hasMore }
}

/// The pane facts a call has locally: size, tty, status-line context and the
/// live terminal's change counter.
public struct TmuxHistoryPane: Equatable, Sendable {
    public var cols: Int
    public var rows: Int
    public var currentTty: String?
    public var statusContext: TmuxStatusContext?
    public var liveGeneration: Int

    public init(
        cols: Int = 80, rows: Int = 24, currentTty: String? = nil,
        statusContext: TmuxStatusContext? = nil, liveGeneration: Int = 0
    ) {
        self.cols = cols
        self.rows = rows
        self.currentTty = currentTty
        self.statusContext = statusContext
        self.liveGeneration = liveGeneration
    }
}

/// Per-session coordinator for the local tmux history snapshot.
/// Port of the state half of lib/app/terminal/tmux_history.dart: touch-down
/// prefetch, gesture entry (cache / wait for the first page / fall back once),
/// the incremental cache with generation staleness, one page per threshold,
/// live-output freeze and the ineligible/warm-up cooldowns. The view, the pill
/// and the renderer stay with the App UI; a fetch is one `Runner` call.
///
/// Not thread-safe by itself: like the panel it mirrors, call it from one
/// task at a time. `waitForIdle` is the only suspension point a caller needs
/// (the fetch itself runs in a stored task, so a gesture can keep moving
/// while the first page is on its way).
public final class TmuxHistoryCoordinator {
    public typealias Runner = @Sendable (_ command: String) async throws -> String

    public struct Fallback: Equatable, Sendable {
        public var delta: Double
        public var reason: String

        public init(delta: Double, reason: String) {
            self.delta = delta
            self.reason = reason
        }
    }

    public enum Entry: Equatable, Sendable {
        /// The snapshot is ready; `takePendingDelta()` says how far to scroll it.
        case entered(stale: Bool)
        /// "Loading history…": the gesture's travel accumulates, nothing remote.
        case waiting
        /// Replay this gesture through today's path, once.
        case fallback(delta: Double)
    }

    public enum ExitReason: String, Equatable, Sendable {
        case bottom, pill, input, disconnected, resize, window, session
    }

    public enum FetchResult: Equatable, Sendable {
        case synced(TmuxHistoryMergeKind)
        case ineligible(String)
        case failed(String)
        case fresh
        case busy

        var isIneligible: Bool {
            if case .ineligible = self { return true }
            return false
        }
    }

    public enum ScrollResult: Equatable, Sendable {
        case none
        case exited(ExitReason)
        case pageRequested
    }

    public enum ForwardResult: Equatable, Sendable {
        case accumulated
        case forward(Double)
        case idle
    }

    public enum LiveOutputResult: Equatable, Sendable {
        case none
        case markedStale
        case exited(ExitReason)
    }

    public private(set) var cache: TmuxHistoryCacheEntry?
    public private(set) var mode: TmuxHistoryMode?
    public private(set) var pendingDelta: Double = 0
    public private(set) var lastExitReason: ExitReason?
    public private(set) var ineligibleUntil: Date?
    public private(set) var warmBlockedUntil: Date?
    public private(set) var lastSyncAt: Date?
    public private(set) var isFetching: Bool = false

    private let runner: Runner
    private var fetchTask: Task<Void, Never>?
    private var fetchGeneration = 0
    private var pendingFallback: Fallback?
    private var lastPagePixels: Double?
    /// A gesture is waiting for its first page; only then does a sync open
    /// history. A prefetch (touch-down, warm-up) refreshes the cache alone.
    private var gestureWaiting = false

    public init(runner: @escaping Runner) {
        self.runner = runner
    }

    deinit {
        // A fetch still in flight must not outlive the session it belongs to.
        fetchTask?.cancel()
    }

    // MARK: - cache

    /// The cached snapshot when it still describes this pane at this size.
    /// Drops it on a resize or a window change (Dart `_tmuxHistoryCacheFor`).
    @discardableResult
    public func validCache(for pane: TmuxHistoryPane) -> TmuxHistoryCacheEntry? {
        guard let entry = cache else { return nil }
        if entry.cols != pane.cols || entry.rows != pane.rows
            || statusContextMoved(entry.statusContext, pane.statusContext) {
            cache = nil
            return nil
        }
        return entry
    }

    /// A touch landed: bring the cache up to date now, so the snapshot is ready
    /// (and fresh) before the gesture becomes a scroll. A tap that is not a
    /// scroll costs one small incremental refresh at most.
    public func prefetch(
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment, now: Date
    ) {
        guard mode == nil else { return }
        // Two rapid touch-downs must not launch two remote syncs: the second
        // one joins the fetch the first started.
        guard !isFetching else { return }
        guard TmuxHistory.gestureEligible(environment) else { return }
        if let entry = validCache(for: pane), entry.generation == pane.liveGeneration {
            return
        }
        startFetch(pane: pane, environment: environment, now: now)
    }

    // MARK: - gesture

    /// Starts (or joins) the gesture's snapshot. A cached snapshot opens at
    /// once and refreshes underneath; without one, the gesture's delta
    /// accumulates under "Loading history…" until the first sync lands. The
    /// gesture always gets an outcome: history, or (only when the sync fails)
    /// today's path.
    public func beginGesture(
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment,
        delta: Double, now: Date
    ) -> Entry {
        if let mode {
            return .entered(stale: mode.newOutput)
        }
        guard environment.connected, TmuxHistory.gestureEligible(environment),
              !(ineligibleUntil.map { now < $0 } ?? false)
        else {
            pendingDelta = 0
            return .fallback(delta: delta)
        }
        pendingDelta += delta
        if let entry = validCache(for: pane) {
            let stale = entry.generation != pane.liveGeneration
            enterMode(entry, stale: stale)
            if stale {
                startFetch(pane: pane, environment: environment, now: now)
            }
            return .entered(stale: stale)
        }
        gestureWaiting = true
        if isFetching { return .waiting }
        startFetch(pane: pane, environment: environment, now: now)
        return .waiting
    }

    /// A move that still belongs to the drag that opened history: accumulate it
    /// until the first page has been positioned, then hand it to the snapshot.
    public func forwardGesture(_ delta: Double) -> ForwardResult {
        if mode != nil { return .forward(delta) }
        if isFetching {
            pendingDelta += delta
            return .accumulated
        }
        return .idle
    }

    /// The accumulated travel since the gesture started, removed.
    public func takePendingDelta() -> Double {
        let delta = pendingDelta
        pendingDelta = 0
        return delta
    }

    /// The replay reason recorded when a fetch could not produce a snapshot,
    /// removed. Nil while the gesture is still waiting or has entered.
    public func takeFallback() -> Fallback? {
        let fallback = pendingFallback
        pendingFallback = nil
        return fallback
    }

    /// Live output while browsing is frozen in the snapshot; the pill says so.
    /// A window or pane change, or a resize, leaves history instead.
    public func noteLiveOutput(pane: TmuxHistoryPane) -> LiveOutputResult {
        if let mode {
            if pane.cols != mode.cols || pane.rows != mode.rows {
                exit(.resize)
                return .exited(.resize)
            }
            if statusContextMoved(mode.statusContext, pane.statusContext) {
                exit(.window)
                return .exited(.window)
            }
            if mode.newOutput { return .none }
            self.mode?.newOutput = true
            return .markedStale
        }
        validCache(for: pane)
        return .none
    }

    /// Called from the live terminal's input paths: any key or IME text returns
    /// to live first, then travels to the remote unchanged. Returns true when
    /// history was open.
    @discardableResult
    public func noteInput() -> Bool {
        pendingDelta = 0
        guard mode != nil else { return false }
        exit(.input)
        return true
    }

    public func exit(_ reason: ExitReason) {
        if mode != nil {
            lastExitReason = reason
        }
        mode = nil
        gestureWaiting = false
        pendingDelta = 0
        pendingFallback = nil
        lastPagePixels = nil
        ineligibleUntil = nil
    }

    /// Scroll position inside the open snapshot. Reaching the bottom leaves
    /// history; reaching within one screen of the top asks for the next page,
    /// once per threshold.
    public func noteScrolled(
        pixels: Double, maxPixels: Double, minPixels: Double, viewport: Double,
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment, now: Date
    ) async -> ScrollResult {
        guard let current = mode else { return .none }
        if pixels >= maxPixels - TmuxHistory.bottomSlack {
            exit(.bottom)
            return .exited(.bottom)
        }
        guard current.hasMore, !current.fetching,
              !environment.selectionActive
        else { return .none }
        if pixels > minPixels + viewport { return .none }
        if let lastPagePixels, abs(lastPagePixels - pixels) < 0.5 { return .none }
        lastPagePixels = pixels

        let base = current.snapshot
        let context = current.statusContext
        guard let command = TmuxHistory.pageCommand(
            currentTty: pane.currentTty, statusContext: context,
            sinceHistorySize: base.historySize, coveredRows: base.coveredRows)
        else { return .none }
        mode?.fetching = true
        var output: String?
        do {
            output = try await runner(command)
        } catch {
            output = nil
        }
        mode?.fetching = false
        guard let output, let page = TmuxHistory.parseSync(output),
              mode?.snapshot == base
        else { return .none }
        let next = TmuxHistory.prepend(base, page: page)
        mode?.snapshot = next
        if let entry = cache, entry.snapshot == base {
            cache = TmuxHistoryCacheEntry(
                snapshot: next, cols: entry.cols, rows: entry.rows,
                statusContext: entry.statusContext, generation: entry.generation)
        }
        return .pageRequested
    }

    /// A pane that cannot use the snapshot (several panes, copy-mode) is not
    /// warmed again for its back-off; a session is refreshed at most once per
    /// `warmMinInterval`.
    public func warmupDue(
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment, now: Date
    ) -> Bool {
        guard mode == nil, TmuxHistory.gestureEligible(environment) else { return false }
        if let warmBlockedUntil, now < warmBlockedUntil { return false }
        if let lastSyncAt,
           now.timeIntervalSince(lastSyncAt) < TmuxHistory.warmMinInterval {
            return false
        }
        if let entry = validCache(for: pane), entry.generation == pane.liveGeneration {
            return false
        }
        return true
    }

    // MARK: - fetch

    /// Runs one sync now and returns its outcome (page fetches do not go
    /// through here; they need the open mode's offset handling).
    public func sync(
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment, now: Date
    ) async -> FetchResult {
        await runSync(pane: pane, environment: environment, now: now)
    }

    /// Waits for the fetch started by `prefetch`/`beginGesture` to settle (and
    /// for any fetch it started in turn). Tests and the panel's "landed"
    /// notification both use it.
    public func waitForIdle() async {
        for _ in 0..<10_000 {
            guard let task = fetchTask else { return }
            _ = await task.value
        }
    }

    private func startFetch(
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment, now: Date
    ) {
        isFetching = true
        fetchGeneration += 1
        let generation = fetchGeneration
        fetchTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.runSync(
                pane: pane, environment: environment, now: now)
            self.finishFetch(
                result, pane: pane, environment: environment, now: now,
                generation: generation)
        }
    }

    private func runSync(
        pane: TmuxHistoryPane, environment: TmuxHistoryEnvironment, now: Date
    ) async -> FetchResult {
        let cols = pane.cols
        let rows = pane.rows
        let context = pane.statusContext
        var since = validCache(for: pane)?.snapshot.historySize
        for _ in 0..<2 {
            guard let command = TmuxHistory.syncCommand(
                currentTty: pane.currentTty, statusContext: context,
                sinceHistorySize: since)
            else { return .failed("command") }
            let output: String
            do {
                output = try await runner(command)
            } catch {
                return .failed("command")
            }
            guard let sync = TmuxHistory.parseSync(output) else {
                return .failed("command")
            }
            if !sync.eligible {
                cache = nil
                warmBlockedUntil = now.addingTimeInterval(
                    TmuxHistory.warmIneligibleBackoff)
                ineligibleUntil = now.addingTimeInterval(
                    TmuxHistory.ineligibleCooldown)
                return .ineligible(sync.skipReason ?? "ineligible")
            }
            if let mode, mode.cols != cols || mode.rows != rows {
                return .failed("resize")
            }
            // Merge with the cache as it is now: a page may have landed meanwhile.
            let current = validCache(for: pane)
            guard let merged = TmuxHistory.merge(
                previous: current?.snapshot, sync: sync)
            else {
                // Refresh misaligned: ask for a full page instead.
                since = nil
                continue
            }
            let entry = TmuxHistoryCacheEntry(
                snapshot: merged.snapshot, cols: cols, rows: rows,
                statusContext: context, generation: pane.liveGeneration)
            cache = entry
            if merged.kind != .replaced, var mode, mode.cols == cols, mode.rows == rows {
                mode.snapshot = entry.snapshot
                self.mode = mode
            }
            return .synced(merged.kind)
        }
        return .failed("command")
    }

    private func finishFetch(
        _ result: FetchResult, pane: TmuxHistoryPane,
        environment: TmuxHistoryEnvironment, now: Date, generation: Int
    ) {
        guard generation == fetchGeneration else { return }
        isFetching = false
        fetchTask = nil
        lastSyncAt = now
        switch result {
        case .synced:
            pendingFallback = nil
            if mode == nil, gestureWaiting, let entry = validCache(for: pane) {
                enterMode(entry, stale: false)
            }
        case .ineligible(let reason), .failed(let reason):
            guard mode == nil else { return }
            let replay = gestureWaiting
            gestureWaiting = false
            if replay, pendingFallback == nil {
                pendingFallback = Fallback(
                    delta: pendingDelta,
                    reason: result.isIneligible ? "ineligible" : reason)
            }
            pendingDelta = 0
            if ineligibleUntil == nil {
                ineligibleUntil = now.addingTimeInterval(
                    TmuxHistory.ineligibleCooldown)
            }
        case .fresh, .busy:
            break
        }
    }

    private func enterMode(_ entry: TmuxHistoryCacheEntry, stale: Bool) {
        gestureWaiting = false
        mode = TmuxHistoryMode(
            snapshot: entry.snapshot, cols: entry.cols, rows: entry.rows,
            statusContext: entry.statusContext, newOutput: stale)
        lastPagePixels = nil
        ineligibleUntil = nil
    }
}

private func statusContextMoved(
    _ recorded: TmuxStatusContext?, _ current: TmuxStatusContext?
) -> Bool {
    guard let recorded, let current else { return false }
    return recorded.sessionPrefix != current.sessionPrefix
        || recorded.windowIndex != current.windowIndex
}
