import Foundation

public enum TmuxTouchScrollMode: Sendable {
    case local
    case keyScroll
    case nativeWheel
    case sideband
    case off
    case auto
}

public enum TmuxScrollTransport: Sendable {
    case local
    case keyScroll
    case nativeWheel
    case sideband
    case off
}

/// Everything the touch-scroll decision needs from the live session, without
/// coupling Sessions to a terminal model. `localAtEdge` means the local
/// scrollback cannot consume this gesture (at its extent limit, or empty),
/// so the mobile auto path forwards it to the remote.
public struct TmuxTouchScrollEnvironment: Equatable, Sendable {
    public var connected: Bool
    public var isMobile: Bool
    public var autoDetected: Bool
    public var mouseReportScroll: Bool
    public var canUseSideband: Bool
    public var hasTmuxPrefix: Bool
    public var localAtEdge: Bool
    public var localScrollbackLines: Int

    public init(
        connected: Bool = true,
        isMobile: Bool = true,
        autoDetected: Bool = true,
        mouseReportScroll: Bool = false,
        canUseSideband: Bool = true,
        hasTmuxPrefix: Bool = true,
        localAtEdge: Bool = false,
        localScrollbackLines: Int = 0
    ) {
        self.connected = connected
        self.isMobile = isMobile
        self.autoDetected = autoDetected
        self.mouseReportScroll = mouseReportScroll
        self.canUseSideband = canUseSideband
        self.hasTmuxPrefix = hasTmuxPrefix
        self.localAtEdge = localAtEdge
        self.localScrollbackLines = localScrollbackLines
    }
}

/// One drained touch-scroll batch. `enterCopyModeSequence` is non-nil only
/// for the key-scroll transport's first upward batch (prefix + `[`).
public struct TmuxScrollDecision: Equatable, Sendable {
    public var transport: TmuxScrollTransport
    public var steps: Int
    public var scrollUp: Bool
    public var enterCopyModeSequence: String?
    /// Local-scrollback travel for the `.local` transport.
    public var localDelta: Double

    public init(
        transport: TmuxScrollTransport,
        steps: Int = 0,
        scrollUp: Bool = true,
        enterCopyModeSequence: String? = nil,
        localDelta: Double = 0
    ) {
        self.transport = transport
        self.steps = steps
        self.scrollUp = scrollUp
        self.enterCopyModeSequence = enterCopyModeSequence
        self.localDelta = localDelta
    }

    public static let ignored = TmuxScrollDecision(transport: .off)
}

/// Pure decisions and scroll math for tmux touch scrolling. Port of the
/// helpers in lib/src/terminal_tmux.dart, lib/app/terminal/tmux_scroll.dart
/// and lib/src/terminal_view/scroll_dispatcher.dart. The generic wheel
/// dispatcher already lives in TerminalUI (NR-104); `TmuxScrollDispatcher`
/// is the same math scoped to the tmux coordinator so Sessions stays
/// dependency-free.
public enum TmuxTouchScroll {
    public static let threshold = 14.0
    public static let maxStepsPerCommand = 96
    public static let maxKeyStepsPerBatch = 8
    public static let minTickDistance = 18.0
    public static let maxEventsPerUpdate = 8

    public static func eventDelta(
        _ delta: Double, lineHeight: Double,
        maxEventsPerUpdate: Int = TmuxTouchScroll.maxEventsPerUpdate
    ) -> Int {
        guard delta.isFinite, lineHeight.isFinite, lineHeight > 0 else { return 0 }
        let tickDistance = max(lineHeight, minTickDistance)
        let ticks = Int((delta / tickDistance).rounded(.towardZero))
        guard ticks != 0 else { return 0 }
        let events = min(abs(ticks), maxEventsPerUpdate)
        return ticks > 0 ? events : -events
    }

    public static func keyScrollMaxEventsPerUpdate(
        accumulatedDelta: Double, lineHeight: Double
    ) -> Int {
        guard accumulatedDelta.isFinite, lineHeight.isFinite, lineHeight > 0 else { return 8 }
        let lineDistance = max(lineHeight, 18.0)
        let pendingLines = Int((abs(accumulatedDelta) / lineDistance).rounded(.towardZero))
        if pendingLines >= 48 { return 64 }
        if pendingLines >= 24 { return 40 }
        if pendingLines >= 12 { return 20 }
        return 8
    }

    public static func runtimeDetected(
        statusLineVisible: Bool, mouseModeActive: Bool, isMobile: Bool
    ) -> Bool {
        statusLineVisible || (!isMobile && mouseModeActive)
    }

    public static func autoShouldUseNativeWheel(
        autoDetected: Bool, mouseReportScroll: Bool
    ) -> Bool {
        autoDetected && mouseReportScroll
    }

    public static func autoShouldUseSideband(
        autoDetected: Bool, isMobile: Bool,
        canUseSideband: Bool, fallbackReady: Bool
    ) -> Bool {
        autoDetected && canUseSideband && !fallbackReady
    }

    public static func autoShouldUseLocalScrollback(
        autoDetected: Bool, isMobile: Bool,
        canUseSideband: Bool, fallbackReady: Bool
    ) -> Bool {
        autoDetected && isMobile && (!canUseSideband || fallbackReady)
    }

    public static func localScrollbackShouldAssistSideband(
        autoMode: Bool, canUseSideband: Bool,
        scrollExtent: Double, viewportExtent: Double
    ) -> Bool {
        guard autoMode, canUseSideband else { return false }
        guard scrollExtent.isFinite, viewportExtent.isFinite else { return false }
        if scrollExtent <= 0 || viewportExtent <= 0 { return true }
        return scrollExtent <= viewportExtent * 2.5
    }

    public static func autoShouldUseKeyScroll(
        autoDetected: Bool, isMobile: Bool, canUseSideband: Bool,
        fallbackReady: Bool, mouseReportScroll: Bool
    ) -> Bool {
        guard autoDetected else { return false }
        if isMobile { return fallbackReady && !mouseReportScroll }
        if mouseReportScroll { return false }
        if fallbackReady { return true }
        return !canUseSideband
    }

    /// True for input the tmux touch-scroll machinery itself produced; such
    /// input must never trigger copy-mode cancellation.
    public static func isScrollSequence(_ text: String, prefix: String?) -> Bool {
        if !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value == 0x0a || $0.value == 0x0b }) {
            return true
        }
        if !text.isEmpty {
            let withoutUp = text.replacingOccurrences(of: "\u{1b}[A", with: "")
            let withoutDown = text.replacingOccurrences(of: "\u{1b}[B", with: "")
            if withoutUp.isEmpty || withoutDown.isEmpty { return true }
        }
        let prefixSequence = TmuxPrefix.sequence(prefix)
        if text == TmuxPrefix.copyModeSequence(prefix) { return true }
        if !prefixSequence.isEmpty,
           text.hasPrefix("\(prefixSequence):send-keys -X -N ") { return true }
        if TmuxPrefix.commandPromptSequence(prefix) == text { return true }
        if text.hasPrefix("send-keys -X -N ") { return true }
        return text == "\u{1b}[5~" || text == "\u{1b}[6~"
    }
}

/// Turns a continuously moving scroll offset into a bounded stream of wheel
/// events; sub-tick remainder and over-cap backlog stay pending.
public struct TmuxScrollDispatcher {
    public static let minTickDistance = 18.0
    public static let maxEventsPerFrame = 8
    public static let maxMomentumEvents = 24

    public private(set) var targetOffset = 0.0
    public private(set) var dispatchedOffset = 0.0
    private var storedLineHeight: Double

    public init(lineHeight: Double) {
        storedLineHeight = lineHeight.isFinite && lineHeight > 0 ? lineHeight : 1
    }

    public var lineHeight: Double {
        get { storedLineHeight }
        set {
            guard newValue.isFinite, newValue > 0 else { return }
            storedLineHeight = newValue
        }
    }

    public var tickDistance: Double { max(storedLineHeight, Self.minTickDistance) }

    public mutating func moveTo(_ offset: Double) {
        guard offset.isFinite else { return }
        targetOffset = offset
    }

    public mutating func resetTo(_ offset: Double) {
        guard offset.isFinite else { return }
        targetOffset = offset
        dispatchedOffset = offset
    }

    private var dueTicks: Int {
        let ticks = (targetOffset - dispatchedOffset) / tickDistance
        guard ticks.isFinite else { return 0 }
        return Int(ticks.rounded(.towardZero))
    }

    public var pendingEvents: Int {
        let ticks = dueTicks
        guard ticks != 0 else { return 0 }
        return (ticks > 0 ? 1 : -1) * min(abs(ticks), Self.maxEventsPerFrame)
    }

    public mutating func takeFrame() -> Int {
        let events = pendingEvents
        dispatchedOffset += tickDistance * Double(events)
        return events
    }

    public mutating func takeAll(maxEvents: Int = maxMomentumEvents) -> Int {
        let ticks = dueTicks
        guard ticks != 0 else { return 0 }
        let events = (ticks > 0 ? 1 : -1) * min(abs(ticks), maxEvents)
        dispatchedOffset += tickDistance * Double(events)
        return events
    }

    public mutating func dropBacklogBeyond(_ maxEvents: Int) {
        let limit = tickDistance * Double(maxEvents)
        let distance = targetOffset - dispatchedOffset
        guard abs(distance) > limit else { return }
        dispatchedOffset = targetOffset - (distance < 0 ? -limit : limit)
    }

    public mutating func reset() {
        targetOffset = 0
        dispatchedOffset = 0
    }
}

/// Stateful touch-scroll coordinator for one tmux pane: accumulates finger
/// travel, picks the transport (sideband / key-scroll / native wheel /
/// local scrollback), tracks copy-mode, and applies the sideband failure
/// cooldown. UI/delegate wiring stays with the caller.
public final class TmuxTouchScrollCoordinator {
    public enum UserInputAction: Equatable, Sendable {
        case passThrough
        case cancelCopyModeThenPass
    }

    public static let sidebandRetryBaseDelay = 0.750
    public static let sidebandRetryMaxDelay = 8.0
    public static let sidebandFallbackFailureCount = 1

    public let mode: TmuxTouchScrollMode
    public let prefix: String?
    public var lineHeight: Double

    public private(set) var copyModeActive = false
    public var selectionOwnsGesture = false {
        didSet {
            if selectionOwnsGesture { pendingDelta = 0 }
        }
    }

    private var pendingDelta = 0.0
    private var sidebandFailures = 0
    private var sidebandRetryAfter: Date?

    public init(mode: TmuxTouchScrollMode, prefix: String?, lineHeight: Double) {
        self.mode = mode
        self.prefix = prefix
        self.lineHeight = lineHeight
    }

    public var tickDistance: Double {
        max(lineHeight.isFinite && lineHeight > 0 ? lineHeight : 18, TmuxTouchScroll.minTickDistance)
    }

    public var hasPendingScroll: Bool { abs(pendingDelta) >= tickDistance }

    /// Dart `_tmuxSidebandFallbackReady`: after the first failure the key
    /// fallback is ready until the retry time arrives.
    public func sidebandFallbackReady(now: Date) -> Bool {
        guard sidebandFailures >= Self.sidebandFallbackFailureCount else { return false }
        guard let retryAfter = sidebandRetryAfter else { return true }
        return now < retryAfter
    }

    public func recordSidebandResult(success: Bool, now: Date) {
        if success {
            sidebandFailures = 0
            sidebandRetryAfter = nil
            return
        }
        sidebandFailures += 1
        let shift = min(max(sidebandFailures - 1, 0), 4)
        let multiplier = Double(1 << shift)
        let delay = min(
            max(Self.sidebandRetryBaseDelay * multiplier, Self.sidebandRetryBaseDelay),
            Self.sidebandRetryMaxDelay)
        sidebandRetryAfter = now.addingTimeInterval(delay)
        // A failed sideband leaves the remote copy-mode state unknown; the
        // key fallback must re-enter with prefix+[ before scrolling.
        copyModeActive = false
    }

    /// Reports the pane's scroll position after a batch; reaching 0 (the
    /// bottom) leaves copy-mode. Returns true when copy-mode was active.
    @discardableResult
    public func noteScrollPosition(_ position: Int) -> Bool {
        guard copyModeActive, position <= 0 else { return false }
        copyModeActive = false
        return true
    }

    public func userInput(_ text: String) -> UserInputAction {
        if TmuxTouchScroll.isScrollSequence(text, prefix: prefix) {
            return .passThrough
        }
        guard copyModeActive else { return .passThrough }
        copyModeActive = false
        pendingDelta = 0
        return .cancelCopyModeThenPass
    }

    public func transport(
        environment: TmuxTouchScrollEnvironment, now: Date
    ) -> TmuxScrollTransport {
        guard environment.connected, mode != .off else { return .off }
        let fallbackReady = sidebandFallbackReady(now: now)
        switch mode {
        case .off:
            return .off
        case .local:
            return .local
        case .sideband:
            return environment.canUseSideband ? .sideband : .off
        case .nativeWheel:
            return environment.mouseReportScroll ? .nativeWheel : .off
        case .keyScroll:
            return environment.autoDetected && environment.hasTmuxPrefix ? .keyScroll : .off
        case .auto:
            if TmuxTouchScroll.autoShouldUseNativeWheel(
                autoDetected: environment.autoDetected || environment.mouseReportScroll,
                mouseReportScroll: environment.mouseReportScroll) {
                return .nativeWheel
            }
            if fallbackReady {
                if environment.hasTmuxPrefix,
                   TmuxTouchScroll.autoShouldUseKeyScroll(
                       autoDetected: environment.autoDetected,
                       isMobile: environment.isMobile,
                       canUseSideband: environment.canUseSideband,
                       fallbackReady: true,
                       mouseReportScroll: environment.mouseReportScroll) {
                    return .keyScroll
                }
                return .local
            }
            if TmuxTouchScroll.autoShouldUseSideband(
                autoDetected: environment.autoDetected,
                isMobile: environment.isMobile,
                canUseSideband: environment.canUseSideband,
                fallbackReady: false),
               environment.localAtEdge || environment.localScrollbackLines == 0 {
                return .sideband
            }
            if TmuxTouchScroll.autoShouldUseLocalScrollback(
                autoDetected: environment.autoDetected,
                isMobile: environment.isMobile,
                canUseSideband: environment.canUseSideband,
                fallbackReady: false) {
                return .local
            }
            if environment.hasTmuxPrefix,
               TmuxTouchScroll.autoShouldUseKeyScroll(
                   autoDetected: environment.autoDetected,
                   isMobile: environment.isMobile,
                   canUseSideband: environment.canUseSideband,
                   fallbackReady: false,
                   mouseReportScroll: environment.mouseReportScroll) {
                return .keyScroll
            }
            return .off
        }
    }

    /// Accumulates one finger movement and drains at most one batch.
    public func drag(
        deltaY: Double, environment: TmuxTouchScrollEnvironment, now: Date
    ) -> TmuxScrollDecision {
        guard deltaY.isFinite, abs(deltaY) >= 0.5 else { return .ignored }
        guard environment.connected, mode != .off else { return .ignored }
        if selectionOwnsGesture {
            pendingDelta = 0
            return .ignored
        }
        pendingDelta += deltaY
        let resolved = transport(environment: environment, now: now)
        switch resolved {
        case .off:
            pendingDelta = 0
            return .ignored
        case .local:
            guard abs(pendingDelta) >= TmuxTouchScroll.threshold else { return .ignored }
            if environment.localAtEdge,
               environment.canUseSideband, !sidebandFallbackReady(now: now),
               environment.autoDetected {
                return drainRemote(transport: .sideband, environment: environment)
            }
            let delta = pendingDelta
            pendingDelta = 0
            return TmuxScrollDecision(
                transport: .local, steps: 0, scrollUp: delta > 0, localDelta: delta)
        case .nativeWheel:
            let steps = TmuxTouchScroll.eventDelta(
                pendingDelta, lineHeight: lineHeight,
                maxEventsPerUpdate: TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
                    accumulatedDelta: pendingDelta, lineHeight: lineHeight))
            guard steps != 0 else { return .ignored }
            return consume(transport: .nativeWheel, events: steps)
        case .sideband:
            return drainRemote(transport: .sideband, environment: environment)
        case .keyScroll:
            return drainRemote(transport: .keyScroll, environment: environment)
        }
    }

    private func drainRemote(
        transport resolved: TmuxScrollTransport,
        environment: TmuxTouchScrollEnvironment
    ) -> TmuxScrollDecision {
        let maxEvents: Int
        switch resolved {
        case .keyScroll:
            maxEvents = TmuxTouchScroll.maxKeyStepsPerBatch
        default:
            maxEvents = min(
                TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
                    accumulatedDelta: pendingDelta, lineHeight: lineHeight),
                TmuxTouchScroll.maxStepsPerCommand)
        }
        let events = TmuxTouchScroll.eventDelta(
            pendingDelta, lineHeight: lineHeight, maxEventsPerUpdate: maxEvents)
        guard events != 0 else { return .ignored }
        let scrollUp = events > 0
        if !scrollUp, !copyModeActive {
            // Scrolling down outside copy-mode sends nothing (and the
            // pending travel is dropped, like the Dart drain on failure).
            pendingDelta = 0
            return .ignored
        }
        var enterSequence: String?
        if resolved == .keyScroll, scrollUp, !copyModeActive {
            let sequence = TmuxPrefix.copyModeSequence(prefix)
            enterSequence = sequence.isEmpty ? nil : sequence
        }
        copyModeActive = true
        return consume(
            transport: resolved, events: events, enterCopyModeSequence: enterSequence)
    }

    private func consume(
        transport resolved: TmuxScrollTransport,
        events: Int,
        enterCopyModeSequence: String? = nil
    ) -> TmuxScrollDecision {
        let steps = abs(events)
        pendingDelta -= tickDistance * Double(events)
        return TmuxScrollDecision(
            transport: resolved, steps: steps, scrollUp: events > 0,
            enterCopyModeSequence: enterCopyModeSequence)
    }
}
