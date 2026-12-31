import Foundation

/// The progress a live replay drain reports to the UI (TF-239 §4.4, P3-1).
///
/// `TerminalView` emits it through `onReplayDrainStatusChanged`; `TerminalScreen`
/// draws the "Syncing…" pill from it. `nil` (the end of a drain) hides the pill.
public struct ReplayDrainStatus: Equatable {
    /// Bytes fed into libghostty since the drain began (for "Syncing… 4.2 MB").
    public var bytesDrained: Int
    /// Seconds since the drain began.
    public var elapsed: TimeInterval
    /// True once the drain has lasted `indicatorDelay` (700 ms): only a
    /// multi-second drain looks hung, so a short one stays silent.
    public var showsIndicator: Bool

    public init(bytesDrained: Int, elapsed: TimeInterval, showsIndicator: Bool) {
        self.bytesDrained = bytesDrained
        self.elapsed = elapsed
        self.showsIndicator = showsIndicator
    }
}

/// TF-239 §4.4 — the pure *replay drain* policy.
///
/// A genuine bulk replay (rotation / `cols` change / reconnect to a long
/// session) starts with a clear (`ESC[2J`/`ESC[3J`) or a scrollback shrink and
/// then streams the whole transcript. Presenting each 32 KiB chunk shows days
/// of history scroll past; instead the view feeds libghostty and keeps the last
/// drawn Metal frame frozen, then presents once when the stream settles.
///
/// This type carries no UIKit and no terminal: the view feeds every remote
/// chunk (with the terminal's row counts and synchronized-output state) and
/// asks, on a timer, whether the drain went quiet or hit the hard cap.
///
/// - **Enter** on a clear inside a post-resize / attach window, or on a
///   sustained burst after a clear, or when a `?2026h` block grows past the
///   bulk threshold.
/// - **Release** on the closing `?2026l`, on a quiet gap `Q`, on the hard cap,
///   or when the user drags.
/// - Normal streaming (no clear, no large sync block) never enters.
public struct ReplayDrainPolicy {
    public enum Reason: Equatable {
        /// A clear / scrollback shrink began a replay.
        case clearReplay
        /// An oversized `?2026h` synchronized block.
        case synchronizedBulk
    }

    /// What the view should do with the chunk it just fed.
    public enum Update: Equatable {
        /// Not draining: the normal path presents the output.
        case none
        /// Draining (entered on this chunk or already inside).
        case draining
        /// Release the drain now (a `?2026l` closed the block that held a clear).
        case release
    }

    public struct Config: Equatable {
        /// A clear is "post-resize" this long after `onDidReportResize`.
        public var postResizeWindow: TimeInterval = 1.500
        /// A clear is "post-attach" this long after `noteAttached()`.
        public var attachWindow: TimeInterval = 2.000
        /// A burst after a clear must cross `burstThreshold` inside this window.
        public var burstWindow: TimeInterval = 0.500
        /// The sustained-burst threshold (256 KiB).
        public var burstThreshold: Int = 256 * 1024
        /// The synchronized block above which the drain takes over (256 KiB).
        public var synchronizedBulkThreshold: Int = 256 * 1024
        /// The quiet threshold's floor.
        public var quietFloor: TimeInterval = 0.150
        /// The quiet threshold's cap, so a noisy link never stalls forever.
        public var quietCap: TimeInterval = 1.000
        /// `Q = max(quietFloor, quietMultiplier * interChunkGapP95)`.
        public var quietMultiplier: Double = 1.5
        /// How many inter-chunk gaps feed the p95.
        public var gapSampleCount: Int = 64
        /// The hard cap, so a genuinely stuck stream still releases.
        public var maxHoldInterval: TimeInterval = 20.0
        /// The drain shows its progress indicator after this long.
        public var indicatorDelay: TimeInterval = 0.700

        public init() {}
    }

    public static let clearScreenSequence = Data([0x1B, 0x5B, 0x32, 0x4A])
    public static let clearScrollbackSequence = Data([0x1B, 0x5B, 0x33, 0x4A])

    public var config: Config

    public private(set) var isDraining = false
    public private(set) var reason: Reason?
    /// Bytes fed into libghostty since the drain began.
    public private(set) var bytesDrained = 0
    /// The drain's start and the last incoming byte's time (the drain clock).
    public private(set) var startedAt: TimeInterval = 0
    public private(set) var lastByteAt: TimeInterval = 0
    /// The quiet threshold `Q` from the observed inter-chunk gaps.
    public private(set) var quietThreshold: TimeInterval

    /// The last time a grid report reached the remote (`onDidReportResize`).
    public var lastResizeReportAt: TimeInterval = -Double.infinity
    /// The last time a session attached / re-attached (`noteAttached()`).
    public var lastAttachAt: TimeInterval = -Double.infinity

    private var clearAt: TimeInterval = -Double.infinity
    private var burstBytes = 0
    private var syncOpen = false
    private var syncBytes = 0
    private var syncHeldClear = false
    private var gaps: [TimeInterval] = []
    private var lastChunkAt: TimeInterval = -Double.infinity
    /// A user drag released a drain: do not re-enter while bytes keep coming,
    /// so the user keeps the scroll control they just took.
    private var reentrySuppressed = false

    public init(config: Config = Config()) {
        self.config = config
        quietThreshold = config.quietFloor
    }

    // MARK: Feeding

    /// Feeds one remote chunk and returns what the view should do with it.
    ///
    /// - Parameter totalRows: `terminal.totalRows` after the chunk.
    /// - Parameter totalBefore: `terminal.totalRows` before the chunk (a shrink
    ///   means the remote dropped scrollback, as a replay does).
    /// - Parameter isSynchronizedOutput: `terminal.synchronizedOutput` after the
    ///   chunk (`DECSET 2026`).
    public mutating func noteChunk(_ data: Data, at now: TimeInterval,
                                   totalRows: Int, totalBefore: Int,
                                   isSynchronizedOutput: Bool) -> Update {
        let bytes = data.count
        let previousGap = lastChunkAt.isFinite ? now - lastChunkAt : .infinity
        recordGap(now: now)
        if reentrySuppressed, previousGap >= quietThreshold { reentrySuppressed = false }
        lastByteAt = now

        let hasClear = data.range(of: Self.clearScreenSequence) != nil
            || data.range(of: Self.clearScrollbackSequence) != nil
            || totalRows < totalBefore

        // A clear opens a short burst window: a replay's bytes follow it fast.
        if hasClear {
            clearAt = now
            burstBytes = bytes
        } else if now - clearAt <= config.burstWindow {
            burstBytes += bytes
        } else if clearAt.isFinite {
            clearAt = -Double.infinity
            burstBytes = 0
        }

        // Track the current `?2026h` block so a huge one can drain and the
        // closing `?2026l` can release a clear-based drain.
        var syncClosed = false
        if isSynchronizedOutput {
            if !syncOpen {
                syncOpen = true
                syncBytes = 0
                syncHeldClear = false
            }
            syncBytes += bytes
            if hasClear { syncHeldClear = true }
        } else if syncOpen {
            syncOpen = false
            syncClosed = true
        }

        if isDraining {
            bytesDrained += bytes
            if syncClosed, syncHeldClear || reason == .synchronizedBulk {
                return .release
            }
            return .draining
        }

        guard !reentrySuppressed else { return .none }

        if hasClear {
            let inResize = now - lastResizeReportAt < config.postResizeWindow
            let inAttach = now - lastAttachAt < config.attachWindow
            if inResize || inAttach {
                enter(.clearReplay, at: now, bytes: bytes)
                return .draining
            }
        }
        if burstBytes >= config.burstThreshold, now - clearAt <= config.burstWindow {
            enter(.clearReplay, at: now, bytes: bytes)
            return .draining
        }
        if syncOpen, syncBytes > config.synchronizedBulkThreshold {
            enter(.synchronizedBulk, at: now, bytes: bytes)
            return .draining
        }
        return .none
    }

    private mutating func enter(_ reason: Reason, at now: TimeInterval, bytes: Int) {
        isDraining = true
        self.reason = reason
        startedAt = now
        lastByteAt = now
        bytesDrained = bytes
        // Only gaps inside a drain shape Q: idle pauses before a replay must not
        // pin a fast LAN drain to the 1 s cap.
        gaps.removeAll(keepingCapacity: true)
        quietThreshold = config.quietFloor
    }

    // MARK: Release

    /// Ends the drain. `syncOpen` keeps tracking a live `?2026h` block.
    public mutating func release() {
        isDraining = false
        reason = nil
        bytesDrained = 0
        startedAt = 0
        lastByteAt = 0
        clearAt = -Double.infinity
        burstBytes = 0
        syncBytes = 0
        syncHeldClear = false
    }

    /// A user started a drag: do not re-enter while the replay keeps arriving.
    public mutating func suppressReentry() {
        reentrySuppressed = true
    }

    /// The quiet `Q` elapsed with no incoming bytes.
    public func shouldReleaseForQuiet(at now: TimeInterval) -> Bool {
        isDraining && now - lastByteAt >= quietThreshold
    }

    /// The hard cap elapsed, whatever the stream is doing.
    public func shouldReleaseForMaxHold(at now: TimeInterval) -> Bool {
        isDraining && now - startedAt >= config.maxHoldInterval
    }

    // MARK: Status

    /// The current progress while draining, `nil` otherwise.
    public func status(at now: TimeInterval) -> ReplayDrainStatus? {
        guard isDraining else { return nil }
        let elapsed = max(0, now - startedAt)
        return ReplayDrainStatus(bytesDrained: bytesDrained, elapsed: elapsed,
                                 showsIndicator: elapsed >= config.indicatorDelay)
    }

    // MARK: Quiet threshold

    private mutating func recordGap(now: TimeInterval) {
        // Only an active drain's gaps shape Q; `lastChunkAt` still advances on
        // every chunk so `previousGap` stays accurate outside a drain.
        if isDraining, lastChunkAt.isFinite {
            gaps.append(max(0, now - lastChunkAt))
            if gaps.count > config.gapSampleCount {
                gaps.removeFirst(gaps.count - config.gapSampleCount)
            }
            recomputeQuietThreshold()
        }
        lastChunkAt = now
    }

    private mutating func recomputeQuietThreshold() {
        let base: TimeInterval
        if gaps.isEmpty {
            base = config.quietFloor
        } else {
            let sorted = gaps.sorted()
            let rank = Int((Double(sorted.count - 1) * 0.95).rounded(.down))
            base = config.quietMultiplier * sorted[min(max(rank, 0), sorted.count - 1)]
        }
        quietThreshold = min(config.quietCap, max(config.quietFloor, base))
    }
}
