import Foundation
import ShinKit

/// #811: the dirty-frame refresher behind Home's live snapshot cards. A connected session marks itself dirty when
/// output arrives; while Home is visible and idle the refresher captures the dirty visible cards at most once per
/// interval, updates them in place and throttles the JPEG write to disk to once per 10 s per key. It pauses while
/// the list scrolls, while Home is off screen and while the app is in the background.
///
/// #979 PW-C2 (P1-3): there is no loop. A dirty visible session arms one delayed refresh at
/// `max(lastRefresh + interval, now)` (10 % timer tolerance); Home becoming visible, a scroll ending or the app
/// becoming active re-arm it through `reconsider()`. With nothing dirty, or Home hidden, nothing is armed and the
/// refresher never wakes. The interval is 1 s, 3 s under Low Power Mode or thermal state `serious` and above.
/// The in-memory path hands the decoded image to the card; JPEG is encoded only for the throttled disk write.
@MainActor
public final class HomeLiveSnapshotRefresher {
    public struct Target: Equatable, Sendable {
        public let sessionID: String
        public let key: String

        public init(sessionID: String, key: String) {
            self.sessionID = sessionID
            self.key = key
        }
    }

    /// One captured frame: the decoded image for the card (a `UIImage` in the app) and the JPEG encoder the disk
    /// write calls.
    public struct Captured {
        public let image: AnyObject
        public let capturedAt: Date
        public let encodeJPEG: @MainActor () async -> Data?

        public init(image: AnyObject, capturedAt: Date, encodeJPEG: @escaping @MainActor () async -> Data?) {
            self.image = image
            self.capturedAt = capturedAt
            self.encodeJPEG = encodeJPEG
        }

        /// An already-encoded frame: the card and the disk write get the same bytes.
        public init(image: Data, capturedAt: Date) {
            self.init(image: image as NSData, capturedAt: capturedAt, encodeJPEG: { image })
        }
    }

    public var isActive: @MainActor () -> Bool = { true }
    public var isVisible: @MainActor () -> Bool = { true }
    public var isScrolling: @MainActor () -> Bool = { false }
    /// The connected sessions currently shown in Continue Working, in card order.
    public var visibleTargets: @MainActor () -> [Target] = { [] }
    /// Captures the session's current thumbnail, or nil when it is blank or unhosted. Must not encode JPEG.
    public var capture: @MainActor (Target) async -> Captured? = { _ in nil }
    /// Applies the fresh image to the visible card in place (no collection-view layout invalidation). The target
    /// carries the session id and the canonical key, so the coordinator can also sync its hot cache.
    public var applyMemory: @MainActor (Target, AnyObject, Date) -> Void = { _, _, _ in }
    /// Writes the JPEG to the cache store (throttled to `diskInterval` per key).
    public var writeDisk: @MainActor (String, Data, Date) async -> Void = { _, _, _ in }
    public var now: @MainActor () -> Date = { Date() }
    /// The one-shot delay. Production sleeps with 10 % tolerance so the system can coalesce the wakeup.
    public var sleep: @Sendable (Duration) async throws -> Void = { delay in
        try await Task.sleep(for: delay, tolerance: delay / 10)
    }
    /// Low Power Mode and thermal state; nil reads as nominal.
    public var powerState: (any PowerStateSource)?

    public let refreshInterval: TimeInterval
    public let constrainedInterval: TimeInterval
    public let diskInterval: TimeInterval
    public let maxVisible: Int

    private var dirty: Set<String> = []
    private var failedCaptures: Set<String> = []
    private var captureSequence: UInt64 = 0
    private var capturing: [String: UInt64] = [:]
    private var forgotten: Set<String> = []
    private var lastRefresh: Date?
    private var lastDisk: [String: Date] = [:]
    private var enabled = false
    private var pending: Task<Void, Never>?
    public private(set) var memoryRefreshes = 0
    public private(set) var diskWrites = 0
    public private(set) var jpegEncodes = 0
    /// Armed refreshes that fired.
    public private(set) var wakeups = 0

    public init(
        refreshInterval: TimeInterval = 1, constrainedInterval: TimeInterval = 3, diskInterval: TimeInterval = 10,
        maxVisible: Int = 8
    ) {
        self.refreshInterval = refreshInterval
        self.constrainedInterval = constrainedInterval
        self.diskInterval = diskInterval
        self.maxVisible = maxVisible
    }

    /// The pacing right now: 1 s, or 3 s under Low Power Mode or thermal state `serious` and above.
    public var currentInterval: TimeInterval {
        powerState?.current.isPowerConstrained == true ? constrainedInterval : refreshInterval
    }

    public func markDirty(_ sessionID: String) {
        dirty.insert(sessionID)
        arm()
    }

    /// True when there is output or a failed capture that still needs a snapshot.
    public func isDirty(_ sessionID: String) -> Bool {
        dirty.contains(sessionID) || failedCaptures.contains(sessionID)
    }

    /// Reserve a departure readback before handing work to Metal. New output during
    /// capture remains dirty, and a failed readback never makes an old thumbnail fresh.
    public func beginDepartureCapture(_ sessionID: String, hasCachedSnapshot: Bool) -> UInt64? {
        guard isDirty(sessionID) || (!hasCachedSnapshot && capturing[sessionID] == nil) else { return nil }
        return beginCapture(sessionID)
    }

    private func beginCapture(_ sessionID: String) -> UInt64 {
        captureSequence += 1
        capturing[sessionID] = captureSequence
        forgotten.remove(sessionID)
        didCapture(sessionID)
        return captureSequence
    }

    /// Only the latest request for a tab owns the dirty state and cache publication.
    @discardableResult
    public func finishDepartureCapture(_ sessionID: String, ticket: UInt64, succeeded: Bool) -> Bool {
        guard capturing[sessionID] == ticket else { return false }
        capturing[sessionID] = nil
        if forgotten.remove(sessionID) == nil && !succeeded { failedCaptures.insert(sessionID) }
        return true
    }

    /// Any capture of the session (tab leave, close, background exit) makes it clean.
    public func didCapture(_ sessionID: String) {
        dirty.remove(sessionID)
        failedCaptures.remove(sessionID)
    }

    public func forget(_ sessionID: String) {
        didCapture(sessionID)
        if capturing[sessionID] != nil { forgotten.insert(sessionID) }
    }

    public func start() {
        enabled = true
        arm()
    }

    public func stop() {
        enabled = false
        disarm()
    }

    /// Home became visible or hidden, its list started or stopped scrolling, or the app phase changed: arms one
    /// refresh when a visible card is dirty, cancels the armed one when Home can no longer refresh.
    public func reconsider() {
        arm()
    }

    /// One refresh. The interval throttle means a caller may tick as often as it likes; at most one refresh per
    /// interval runs. Returns the number of memory refreshes done.
    @discardableResult
    public func tick(now date: Date) async -> Int {
        guard !dirty.isEmpty, isActive(), isVisible(), !isScrolling() else { return 0 }
        // A millisecond of slack so a timer that fires on the deadline is never turned away by rounding.
        if let lastRefresh, date.timeIntervalSince(lastRefresh) < currentInterval - 0.001 { return 0 }
        let targets = dirtyVisibleTargets()
        guard !targets.isEmpty else { return 0 }
        lastRefresh = date
        var refreshed = 0
        for target in targets {
            guard isActive(), isVisible(), !isScrolling() else { break }
            guard dirty.contains(target.sessionID) else { continue }
            let ticket = beginCapture(target.sessionID)
            let captured = await capture(target)
            guard finishDepartureCapture(target.sessionID, ticket: ticket, succeeded: captured != nil),
                  let captured else { continue }
            applyMemory(target, captured.image, captured.capturedAt)
            memoryRefreshes += 1
            refreshed += 1
            if let last = lastDisk[target.key], date.timeIntervalSince(last) < diskInterval { continue }
            lastDisk[target.key] = date
            jpegEncodes += 1
            guard let jpeg = await captured.encodeJPEG() else { continue }
            diskWrites += 1
            await writeDisk(target.key, jpeg, captured.capturedAt)
        }
        return refreshed
    }

    /// Captures the front session synchronously on the way to the background, and only when it is dirty since its
    /// last capture: at most one Metal render on the main thread instead of one per open tab. Every exit also
    /// persists the snapshot store's LRU order once, off the main thread (#680). Returns the captured ids.
    @discardableResult
    public func captureForBackgroundExit(
        front: String?, captureSync: (String) -> Bool, flushIndex: @escaping @Sendable () async -> Void
    ) -> [String] {
        Task.detached(priority: .utility) { await flushIndex() }
        guard let front, let ticket = beginDepartureCapture(front, hasCachedSnapshot: true) else { return [] }
        let succeeded = captureSync(front)
        finishDepartureCapture(front, ticket: ticket, succeeded: succeeded)
        return succeeded ? [front] : []
    }

    private var canRefresh: Bool {
        enabled && !dirty.isEmpty && isActive() && isVisible() && !isScrolling()
    }

    private func dirtyVisibleTargets() -> [Target] {
        var seen: Set<String> = []
        return visibleTargets().prefix(maxVisible).filter { target in
            dirty.contains(target.sessionID) && seen.insert(target.sessionID).inserted
        }
    }

    private func arm() {
        guard canRefresh else {
            disarm()
            return
        }
        guard pending == nil, !dirtyVisibleTargets().isEmpty else { return }
        let current = now()
        let due = lastRefresh.map { $0.addingTimeInterval(currentInterval) } ?? current
        let delay = max(0, due.timeIntervalSince(current))
        let sleep = self.sleep
        pending = Task { [weak self] in
            if delay > 0 {
                guard (try? await sleep(.seconds(delay))) != nil else { return }
            }
            guard !Task.isCancelled, let self else { return }
            self.pending = nil
            self.wakeups += 1
            await self.tick(now: self.now())
            self.arm()
        }
    }

    private func disarm() {
        pending?.cancel()
        pending = nil
    }
}
