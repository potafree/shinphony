import Foundation
import Metal
import os
import QuartzCore
import ShinKit
import ShinModels
import TerminalRenderer

public struct FrameTick: Equatable {
    public var timestamp: Double
    public var targetTimestamp: Double

    public init(timestamp: Double, targetTimestamp: Double) {
        self.timestamp = timestamp
        self.targetTimestamp = targetTimestamp
    }
}

public struct FrameRateRange: Equatable {
    public var minimum: Float
    public var maximum: Float
    public var preferred: Float

    public init(minimum: Float, maximum: Float, preferred: Float) {
        self.minimum = minimum
        self.maximum = maximum
        self.preferred = preferred
    }

    /// While scrolling or drawing on a ProMotion panel (NR-16c).
    public static let active = FrameRateRange(minimum: 80, maximum: 120, preferred: 120)
}

/// A display clock: a `CADisplayLink` in the app, a manual source in tests.
public protocol FrameTickSource: AnyObject {
    var onTick: ((FrameTick) -> Void)? { get set }
    var isPaused: Bool { get set }
    var frameRateRange: FrameRateRange? { get set }
    func invalidate()
}

/// The one display clock of a terminal view (NR-16c). Each tick steps the
/// touch scroller first, then captures the frame for the offset of this
/// tick, then lets the render loop draw it. Main thread.
///
/// #979 PW-B (P0-3): a budgeted clock asks the display for the range of its
/// most demanding reason (`FrameDemand`: scroll, output, partial output,
/// blink), clamped by the Frame Rate setting, Low Power Mode and heat
/// (`FrameBudget`), and writes the range only when it changes. It pauses the
/// link when nothing wants frames or the budget says 0 Hz. An unbudgeted
/// clock (the default, bare tests) keeps the NR-16c 80-120 Hz range.
public final class FrameClock {
    public private(set) var source: FrameTickSource
    /// Advances scrolling; returns whether it needs more frames.
    public var stepScroll: ((FrameTick) -> Bool)?
    /// Captures and submits a frame.
    public var capture: ((FrameTick) -> Void)?
    public private(set) var isScrolling = false
    public private(set) var captureRequested = false
    public private(set) var lastTick: FrameTick?
    private var renderDriver: ClockFrameDriver?
    /// Whether `FrameBudget` chooses the range.
    public let isBudgeted: Bool
    /// The scroll band while `isScrolling`: `.scrollActive` for a drag or a fast fling, `.scrollDecelerating` for
    /// the slow tail.
    public var scrollDemand: FrameDemand = .scrollActive {
        didSet { if scrollDemand != oldValue { update() } }
    }
    public var frameRateSetting: TerminalFrameRateSetting = .auto {
        didSet { if frameRateSetting != oldValue { update() } }
    }
    public var powerState: PowerStateSnapshot = .nominal {
        didSet { if powerState != oldValue { update() } }
    }
    /// The reasons of the capture waiting for the next tick.
    private var captureDemands: Set<FrameDemand> = []
    /// What a render-only frame (no capture, no scroll) is for: the last capture's reason, or a blink flip.
    private var renderDemand: FrameDemand = .output
    /// The range last handed to the source; `nil` while paused by the budget.
    public private(set) var currentRange: FrameRateRangeSpec?

    public init(source: FrameTickSource, budgeted: Bool = false) {
        self.source = source
        isBudgeted = budgeted
        attach(source)
    }

    /// Swaps the clock's source (host tests drive a manual one).
    public func replaceSource(_ newSource: FrameTickSource) {
        source.onTick = nil
        source.invalidate()
        source = newSource
        attach(newSource)
        update()
    }

    private func attach(_ source: FrameTickSource) {
        source.isPaused = true
        source.onTick = { [weak self] tick in self?.tick(tick) }
    }

    /// The driver for a new render loop; the previous one is detached.
    public func makeRenderDriver() -> ClockFrameDriver {
        renderDriver?.clock = nil
        let driver = ClockFrameDriver()
        driver.clock = self
        renderDriver = driver
        return driver
    }

    public func startScrolling() {
        isScrolling = true
        update()
    }

    public func stopScrolling() {
        isScrolling = false
        update()
    }

    public func requestCapture(_ demand: FrameDemand = .output) {
        captureRequested = true
        if demand != .none { captureDemands.insert(demand) }
        update()
    }

    /// Drops a capture that has not run yet (the view stopped drawing).
    public func cancelCapture() {
        captureRequested = false
        captureDemands.removeAll()
        update()
    }

    /// The reason of the next render-only frame. A blink never lowers a frame
    /// the render loop still owes for output.
    public func noteRenderDemand(_ demand: FrameDemand) {
        if demand == .blink, renderDriver?.wantsFrames == true, renderDemand != .blink { return }
        renderDemand = demand
    }

    public var isActive: Bool { isScrolling || captureRequested || (renderDriver?.wantsFrames ?? false) }

    /// The reasons that want frames right now.
    public var demands: Set<FrameDemand> {
        var demands = Set<FrameDemand>()
        if isScrolling { demands.insert(scrollDemand) }
        if captureRequested { demands.formUnion(captureDemands.isEmpty ? [.output] : captureDemands) }
        if renderDriver?.wantsFrames ?? false { demands.insert(renderDemand) }
        return demands
    }

    func tick(_ tick: FrameTick) {
        lastTick = tick
        if isScrolling { isScrolling = stepScroll?(tick) ?? false }
        if captureRequested {
            captureRequested = false
            let reasons = captureDemands
            captureDemands.removeAll()
            if let strongest = Self.strongest(reasons) { renderDemand = strongest }
            capture?(tick)
        }
        renderDriver?.fire()
        update()
    }

    func update() {
        guard isActive else {
            if !source.isPaused { source.isPaused = true }
            return
        }
        let range: FrameRateRange
        if isBudgeted {
            guard let spec = FrameBudget.range(for: demands, setting: frameRateSetting, power: powerState) else {
                currentRange = nil
                if !source.isPaused { source.isPaused = true }
                return
            }
            currentRange = spec
            range = FrameRateRange(minimum: spec.minimum, maximum: spec.maximum, preferred: spec.preferred)
        } else {
            range = .active
        }
        if source.frameRateRange != range { source.frameRateRange = range }
        if source.isPaused { source.isPaused = false }
    }

    private static func strongest(_ demands: Set<FrameDemand>) -> FrameDemand? {
        let order: [FrameDemand] = [.scrollActive, .scrollDecelerating, .output, .overlay, .partialOutput, .blink]
        return order.first(where: demands.contains)
    }

    public func invalidate() {
        source.onTick = nil
        source.invalidate()
    }
}

/// The render loop's `FrameDriver` on a `FrameClock`: `resume` and `pause`
/// say whether the loop wants frames (any thread); the clock fires it right
/// after the capture of each tick. Both reach the clock on the main thread,
/// so a pause stops the link before the next tick instead of after one more.
public final class ClockFrameDriver: FrameDriver {
    public var onTick: (() -> Void)?
    fileprivate weak var clock: FrameClock?
    private let lock = NSLock()
    private var wants = false

    var wantsFrames: Bool {
        lock.lock()
        defer { lock.unlock() }
        return wants
    }

    public func resume() {
        lock.lock()
        wants = true
        lock.unlock()
        updateClock()
    }

    public func pause() {
        lock.lock()
        let wanted = wants
        wants = false
        lock.unlock()
        if wanted { updateClock() }
    }

    private func updateClock() {
        if Thread.isMainThread {
            clock?.update()
        } else {
            DispatchQueue.main.async { [weak self] in self?.clock?.update() }
        }
    }

    fileprivate func fire() {
        if wantsFrames { onTick?() }
    }
}

#if os(iOS)
/// `CADisplayLink` on the main run loop (common modes, so it ticks during
/// tracking and deceleration).
public final class DisplayLinkTickSource: NSObject, FrameTickSource {
    public var onTick: ((FrameTick) -> Void)?
    private var link: CADisplayLink?
    /// Display links made by this type (tests check one per view).
    public private(set) static var created = 0

    public override init() {
        super.init()
        let link = CADisplayLink(target: self, selector: #selector(fire(_:)))
        link.isPaused = true
        link.add(to: .main, forMode: .common)
        self.link = link
        Self.created += 1
    }

    @objc private func fire(_ link: CADisplayLink) {
        onTick?(FrameTick(timestamp: link.timestamp, targetTimestamp: link.targetTimestamp))
    }

    public var isPaused: Bool {
        get { link?.isPaused ?? true }
        set { link?.isPaused = newValue }
    }

    public var frameRateRange: FrameRateRange? {
        didSet {
            guard let range = frameRateRange else { return }
            link?.preferredFrameRateRange = CAFrameRateRange(minimum: range.minimum, maximum: range.maximum,
                                                             preferred: range.preferred)
        }
    }

    public func invalidate() {
        link?.invalidate()
        link = nil
    }
}
#endif

/// Opt-in per-frame trace (NR-16c), os_log subsystem
/// `net.potafree.shinphony`, category `frames`. Enabled by the user default
/// `ShinFrameTrace` (launch argument `-ShinFrameTrace YES`). One line per
/// presented frame; nothing is formatted when it is off.
public struct FrameTrace {
    public static let defaultsKey = "ShinFrameTrace"
    private static let logger = Logger(subsystem: "net.potafree.shinphony", category: "frames")

    public let isEnabled: Bool
    private let sink: (String) -> Void

    public init(isEnabled: Bool, sink: ((String) -> Void)? = nil) {
        self.isEnabled = isEnabled
        self.sink = sink ?? { FrameTrace.logger.notice("\($0, privacy: .public)") }
    }

    public static func isEnabled(in defaults: UserDefaults) -> Bool {
        defaults.bool(forKey: defaultsKey)
    }

    public static var standard: FrameTrace { FrameTrace(isEnabled: isEnabled(in: .standard)) }

    func record(_ placement: FramePlacement?, _ stamp: FrameStamp?, presentedTime: Double) {
        guard isEnabled else { return }
        let fields: [String] = [
            "seq=\(stamp?.sequence ?? -1)",
            String(format: "link=%.6f", stamp?.linkTime ?? 0),
            String(format: "target=%.6f", stamp?.targetTime ?? 0),
            String(format: "offset=%.3f", stamp?.scrollOffset ?? 0),
            "top=\(placement?.topRow ?? -1)",
            String(format: "inrow=%.3f", placement?.inRowOffset ?? 0),
            "drawn=\(placement?.inRowPixels ?? 0)",
            String(format: "layer=%.3f", stamp?.layerOriginY ?? 0),
            String(format: "presented=%.6f", presentedTime)
        ]
        sink("frame " + fields.joined(separator: " "))
    }
}

/// Presents each drawable as soon as its commands are scheduled (render
/// queue). The rows already carry their in-row offset, so nothing on the
/// layer has to change with it. Reports each frame's placement and, when
/// the trace is on, one line once the drawable reached the screen.
public final class DrawablePresenter: FramePresenter {
    private let trace: FrameTrace
    private let onPresented: (FramePlacement?, FrameStamp?) -> Void

    public init(trace: FrameTrace, onPresented: @escaping (FramePlacement?, FrameStamp?) -> Void) {
        self.trace = trace
        self.onPresented = onPresented
    }

    public func present(_ drawable: MTLDrawable?, placement: FramePlacement?) {
        present(drawable, placement: placement, stamp: nil)
    }

    public func present(_ drawable: MTLDrawable?, placement: FramePlacement?, stamp: FrameStamp?) {
        if trace.isEnabled {
            #if targetEnvironment(simulator)
            // The simulator's MTLDrawable has no presented handler; record the submit time.
            trace.record(placement, stamp, presentedTime: CACurrentMediaTime())
            #else
            if let drawable {
                let trace = trace
                drawable.addPresentedHandler { shown in
                    trace.record(placement, stamp, presentedTime: shown.presentedTime)
                }
            } else {
                trace.record(placement, stamp, presentedTime: CACurrentMediaTime())
            }
            #endif
        }
        drawable?.present()
        onPresented(placement, stamp)
    }
}
