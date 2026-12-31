import CoreGraphics
import Foundation

/// Ordered outputs emitted by `ScreenGestureEngine` for one touch or timer tick.
public enum ScreenGestureOutput: Sendable, Equatable {
    case pointer(x: Int, y: Int, buttons: Int)
    case scroll(x: Int, y: Int, dx: Int, dy: Int)
    case haptic(ScreenHapticKind)
    case viewportChanged(zoom: CGFloat, visibleFrameRect: CGRect)
    case regionRequest(CGRect?)
    case keyboardVisibility(show: Bool)
    case toggleControls
}

/// Region magnifier / zoom lens geometry and bidirectional coordinate mapper.
public struct ScreenRegionMagnifier: Sendable, Equatable {
    public static let minMagnification: CGFloat = 1.6
    public static let maxMagnification: CGFloat = 5.0

    public private(set) var isActive: Bool
    public private(set) var centerInFrame: CGPoint
    public private(set) var magnification: CGFloat
    public var lensSize: CGSize

    public init(
        isActive: Bool = false,
        centerInFrame: CGPoint = .zero,
        magnification: CGFloat = 2.5,
        lensSize: CGSize = CGSize(width: 180, height: 120)
    ) {
        self.isActive = isActive
        self.centerInFrame = centerInFrame
        self.magnification = min(Self.maxMagnification, max(Self.minMagnification, magnification))
        self.lensSize = lensSize
    }

    public mutating func activate(at center: CGPoint, magnification mag: CGFloat = 2.5, frameSize: CGSize) {
        isActive = true
        magnification = min(Self.maxMagnification, max(Self.minMagnification, mag))
        centerInFrame = Self.clampPoint(center, frameSize: frameSize)
    }

    public mutating func move(to center: CGPoint, frameSize: CGSize) {
        centerInFrame = Self.clampPoint(center, frameSize: frameSize)
    }

    public mutating func deactivate() {
        isActive = false
    }

    public func lensRectInView(viewSize: CGSize, margin: CGFloat = 12) -> CGRect {
        let w = min(lensSize.width, max(44, viewSize.width - 2 * margin))
        let h = min(lensSize.height, max(44, viewSize.height - 2 * margin))
        let x = min(max(margin, (viewSize.width - w) / 2.0), max(margin, viewSize.width - margin - w))
        let y = min(max(margin, margin + 52), max(margin, viewSize.height - margin - h))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    public func sourceRegionInFrame(frameSize: CGSize) -> CGRect {
        guard frameSize.width >= 2, frameSize.height >= 2 else {
            return CGRect(origin: .zero, size: frameSize)
        }
        let maxEvenW = max(2.0, floor(frameSize.width / 2.0) * 2.0)
        let maxEvenH = max(2.0, floor(frameSize.height / 2.0) * 2.0)
        let desiredW = min(maxEvenW, max(2.0, floor(((lensSize.width * 2.0) / magnification) / 2.0) * 2.0))
        let desiredH = min(maxEvenH, max(2.0, floor(((lensSize.height * 2.0) / magnification) / 2.0) * 2.0))

        let rawLeft = min(max(0, centerInFrame.x - desiredW / 2.0), max(0, maxEvenW - desiredW))
        let rawTop = min(max(0, centerInFrame.y - desiredH / 2.0), max(0, maxEvenH - desiredH))
        let evenLeft = min(max(0, floor(rawLeft / 2.0) * 2.0), max(0, maxEvenW - desiredW))
        let evenTop = min(max(0, floor(rawTop / 2.0) * 2.0), max(0, maxEvenH - desiredH))

        return CGRect(x: evenLeft, y: evenTop, width: desiredW, height: desiredH)
    }

    public func lensPointToFrame(_ lensLocalPoint: CGPoint, frameSize: CGSize) -> CGPoint {
        let src = sourceRegionInFrame(frameSize: frameSize)
        guard lensSize.width > 0, lensSize.height > 0, src.width > 0, src.height > 0 else { return .zero }
        let u = lensLocalPoint.x / lensSize.width
        let v = lensLocalPoint.y / lensSize.height
        return CGPoint(
            x: src.minX + u * src.width,
            y: src.minY + v * src.height
        )
    }

    public func framePointToLens(_ framePoint: CGPoint, frameSize: CGSize) -> CGPoint {
        let src = sourceRegionInFrame(frameSize: frameSize)
        guard lensSize.width > 0, lensSize.height > 0, src.width > 0, src.height > 0 else { return .zero }
        let u = (framePoint.x - src.minX) / src.width
        let v = (framePoint.y - src.minY) / src.height
        return CGPoint(
            x: u * lensSize.width,
            y: v * lensSize.height
        )
    }

    private static func clampPoint(_ point: CGPoint, frameSize: CGSize) -> CGPoint {
        guard frameSize.width > 0, frameSize.height > 0 else { return .zero }
        return CGPoint(
            x: min(max(0, point.x), max(0, frameSize.width - 1)),
            y: min(max(0, point.y), max(0, frameSize.height - 1))
        )
    }
}

/// Deterministic touch, trackpad, pinch-zoom, scroll, and Region HD request state machine (`NR-88`).
public final class ScreenGestureEngine {
    public static let slop: CGFloat = 8.0
    public static let tapJitter: CGFloat = 4.0
    public static let tapMaxMicros: Int64 = 300_000
    public static let doubleTapWindowMicros: Int64 = 300_000
    public static let holdTimeMicros: Int64 = 350_000
    public static let multiTapMaxMicros: Int64 = 500_000
    public static let grabRadius: CGFloat = 28.0
    public static let scrollStart: CGFloat = 10.0
    public static let scrollStep: CGFloat = 24.0
    public static let threeFingerSwipeThreshold: CGFloat = 40.0
    public static let frameStepMicros: Int64 = 16_000
    /// A Region HD request goes out only once the viewport has been still this long (Engine C protocol: the
    /// host re-encodes on every request, so pinch/pan must not thrash it 60 times a second).
    public static let regionSettleMicros: Int64 = 400_000

    private static let pinchStartRatio: CGFloat = 0.08
    private static let velocityWindowMicros: Int64 = 50_000
    private static let momentumMinSpeed: CGFloat = 300.0
    private static let momentumStopSpeed: CGFloat = 40.0
    private static let momentumTauSeconds: Double = 0.35
    private static let edgeFollowMargin: CGFloat = 32.0

    private struct ActiveTouch {
        let down: CGPoint
        let startedAt: Int64
        var last: CGPoint
    }

    private enum GesturePhase {
        case none
        case one
        case cursor
        case directPan
        case drag
        case two
        case three
        case four
        case ignored
    }

    private enum TwoFingerMode {
        case undecided
        case scroll
        case pinch
    }

    public var mode: ScreenInputMode
    public var trackpadSpeed: CGFloat
    public var isZoomLocked: Bool = false

    public private(set) var viewport: ScreenViewport
    public private(set) var trackpad: ScreenTrackpadCursor
    public private(set) var magnifier = ScreenRegionMagnifier()
    public private(set) var requestedRegion: CGRect?

    private var touches: [Int: ActiveTouch] = [:]
    private var touchOrder: [Int] = []
    private var gesture: GesturePhase = .none
    private var now: Int64 = 0

    private var oneID: Int?
    private var tapAgain = false
    private var holdAt: Int64?
    private var isHeld = false
    private var isGrab = false
    private var pendingClickAt: Int64?
    private var dragStartCursor: (x: Int, y: Int)?
    private var dragFelt = false

    private var twoMode: TwoFingerMode = .undecided
    private var twoA: Int?
    private var twoB: Int?
    private var twoStartedAt: Int64 = 0
    private var twoTap = false
    private var twoStartCentroid: CGPoint = .zero
    private var lastCentroid: CGPoint = .zero
    private var twoStartSpread: CGFloat = 0
    private var pinchStartZoom: CGFloat = 1.0
    private var pinchAnchor: CGPoint = .zero
    private var scrollTravel: CGPoint = .zero
    private var lastMoveAt: Int64 = 0

    private var rightClickAt: Int64?
    private var rightClickFocal: CGPoint?

    private var threeStart: CGPoint = .zero
    private var threeFired = false
    private var multiMoved = false
    private var multiStartAt: Int64 = 0

    /// Region HD request waiting for the viewport to settle: the wanted region (nil = whole picture) and when
    /// it may go out. `regionSettleArmed` means "armed by a call without a timestamp": the next `tick` dates it.
    private var pendingRegion: CGRect??
    private var regionSettleAt: Int64?
    private var regionSettleArmed = false

    private var samples: [(at: Int64, point: CGPoint)] = []
    private var scrollMomentum: CGPoint?
    private var momentumAt: Int64 = 0

    public init(
        viewport: ScreenViewport,
        mode: ScreenInputMode = .trackpad,
        trackpadSpeed: CGFloat = 1.0
    ) {
        self.viewport = viewport
        self.mode = mode
        self.trackpadSpeed = trackpadSpeed
        self.trackpad = ScreenTrackpadCursor(
            width: max(1, Int(viewport.frameSize.width)),
            height: max(1, Int(viewport.frameSize.height)),
            speed: 1.0
        )
    }

    public var nextDeadlineMicros: Int64? {
        var candidates: [Int64] = []
        if gesture == .one && !isHeld, let holdAt {
            candidates.append(holdAt)
        }
        if touches.isEmpty {
            if let pendingClickAt { candidates.append(pendingClickAt) }
            if let rightClickAt { candidates.append(rightClickAt) }
            if viewport.isOverscrolled { candidates.append(now + Self.frameStepMicros) }
        }
        if scrollMomentum != nil {
            candidates.append(now + Self.frameStepMicros)
        }
        if pendingRegion != nil {
            candidates.append(regionSettleAt ?? now + Self.frameStepMicros)
        }
        return candidates.min()
    }

    @discardableResult
    public func resize(view: CGSize? = nil, frame: CGSize? = nil) -> [ScreenGestureOutput] {
        viewport.resize(view: view, frame: frame)
        if let frame, frame.width > 0, frame.height > 0 {
            let newW = max(1, Int(frame.width))
            let newH = max(1, Int(frame.height))
            if trackpad.width <= 1 && trackpad.height <= 1 {
                trackpad = ScreenTrackpadCursor(width: newW, height: newH, speed: 1.0)
            } else {
                trackpad.resize(width: newW, height: newH)
            }
        }
        var out: [ScreenGestureOutput] = []
        syncRegion(into: &out, immediate: true)
        return out
    }

    public func syncViewport(_ updated: ScreenViewport) {
        viewport = updated
        if updated.frameSize.width > 0, updated.frameSize.height > 0 {
            let newW = max(1, Int(updated.frameSize.width))
            let newH = max(1, Int(updated.frameSize.height))
            if trackpad.width <= 1 && trackpad.height <= 1 {
                trackpad = ScreenTrackpadCursor(width: newW, height: newH, speed: 1.0)
            } else if trackpad.width != newW || trackpad.height != newH {
                trackpad.resize(width: newW, height: newH)
            }
        }
    }

    public func touchDown(id: Int, at point: CGPoint, nowMicros: Int64) -> [ScreenGestureOutput] {
        var out: [ScreenGestureOutput] = []
        advance(to: nowMicros)
        scrollMomentum = nil
        if touches[id] == nil {
            touchOrder.append(id)
        }
        touches[id] = ActiveTouch(down: point, startedAt: nowMicros, last: point)

        switch touches.count {
        case 1:
            flushExpired(into: &out, nowMicros: nowMicros)
            gesture = .one
            oneID = id
            samples = [(nowMicros, point)]
            isHeld = false
            isGrab = false
            holdAt = nil

            if mode == .trackpad {
                tapAgain = (pendingClickAt != nil)
                if !tapAgain {
                    holdAt = nowMicros + Self.holdTimeMicros
                    let cursorView = viewport.toView(CGPoint(x: CGFloat(trackpad.x), y: CGFloat(trackpad.y)))
                    isGrab = hypot(cursorView.x - point.x, cursorView.y - point.y) <= Self.grabRadius
                }
            } else {
                tapAgain = false
                holdAt = nowMicros + Self.holdTimeMicros
            }

        case 2:
            if gesture == .one || gesture == .cursor || gesture == .directPan {
                startTwo(into: &out, nowMicros: nowMicros)
            }

        case 3:
            if gesture == .two || gesture == .one {
                gesture = .three
                threeStart = centroidOfCurrentTouches()
                threeFired = false
                multiMoved = false
                multiStartAt = touches.values.map(\.startedAt).min() ?? nowMicros
                twoTap = false
            }

        case 4:
            if gesture == .three {
                gesture = .four
            }

        default:
            break
        }
        return out
    }

    public func touchMove(id: Int, at point: CGPoint, nowMicros: Int64) -> [ScreenGestureOutput] {
        guard var touch = touches[id] else { return [] }
        advance(to: nowMicros)
        let previous = touch.last
        touch.last = point
        touches[id] = touch

        let delta = CGPoint(x: point.x - previous.x, y: point.y - previous.y)
        let movedFromDown = hypot(point.x - touch.down.x, point.y - touch.down.y)
        var out: [ScreenGestureOutput] = []

        switch gesture {
        case .one where id == oneID:
            samples.append((nowMicros, point))
            fireHoldIfDue(into: &out, nowMicros: nowMicros)

            if mode == .trackpad {
                if tapAgain || (isGrab && movedFromDown > Self.tapJitter) || (isHeld && movedFromDown > Self.tapJitter) {
                    gesture = .drag
                    pendingClickAt = nil
                    tapAgain = false
                    dragStartCursor = (trackpad.x, trackpad.y)
                    dragFelt = isHeld
                    out.append(.pointer(x: trackpad.x, y: trackpad.y, buttons: ScreenPointerButtons.left))
                    dragTrackpad(delta: delta, touch: touch, into: &out)
                } else if isHeld {
                    break
                } else {
                    moveTrackpadCursor(delta: delta, buttons: ScreenPointerButtons.none, into: &out)
                    if movedFromDown > Self.slop {
                        gesture = .cursor
                    }
                }
            } else {
                if isHeld && movedFromDown > Self.tapJitter {
                    gesture = .drag
                    dragFelt = true
                    let startPx = mappedPixel(for: touch.down)
                    dragStartCursor = startPx
                    trackpad.moveTo(x: CGFloat(startPx.x), y: CGFloat(startPx.y))
                    out.append(.pointer(x: startPx.x, y: startPx.y, buttons: ScreenPointerButtons.left))
                    let curPx = mappedPixel(for: point)
                    trackpad.moveTo(x: CGFloat(curPx.x), y: CGFloat(curPx.y))
                    if curPx.x != startPx.x || curPx.y != startPx.y {
                        out.append(.pointer(x: curPx.x, y: curPx.y, buttons: ScreenPointerButtons.left))
                    }
                    followFramePointIfZoomed(CGPoint(x: CGFloat(curPx.x), y: CGFloat(curPx.y)), into: &out)
                } else if isHeld {
                    break
                } else if movedFromDown > Self.slop {
                    holdAt = nil
                    if viewport.zoom > 1.01 {
                        gesture = .directPan
                        applyViewportPan(delta, elastic: true, into: &out)
                    } else {
                        gesture = .cursor
                        let curPx = mappedPixel(for: point)
                        trackpad.moveTo(x: CGFloat(curPx.x), y: CGFloat(curPx.y))
                        out.append(.pointer(x: curPx.x, y: curPx.y, buttons: ScreenPointerButtons.none))
                    }
                }
            }

        case .cursor where id == oneID:
            samples.append((nowMicros, point))
            if mode == .trackpad {
                moveTrackpadCursor(delta: delta, buttons: ScreenPointerButtons.none, into: &out)
            } else {
                let curPx = mappedPixel(for: point)
                trackpad.moveTo(x: CGFloat(curPx.x), y: CGFloat(curPx.y))
                out.append(.pointer(x: curPx.x, y: curPx.y, buttons: ScreenPointerButtons.none))
            }

        case .directPan where id == oneID:
            samples.append((nowMicros, point))
            applyViewportPan(delta, elastic: true, into: &out)

        case .drag where id == oneID:
            samples.append((nowMicros, point))
            if mode == .trackpad {
                dragTrackpad(delta: delta, touch: touch, into: &out)
            } else {
                let curPx = mappedPixel(for: point)
                trackpad.moveTo(x: CGFloat(curPx.x), y: CGFloat(curPx.y))
                out.append(.pointer(x: curPx.x, y: curPx.y, buttons: ScreenPointerButtons.left))
                followFramePointIfZoomed(CGPoint(x: CGFloat(curPx.x), y: CGFloat(curPx.y)), into: &out)
            }

        case .two where id == twoA || id == twoB:
            moveTwo(into: &out, nowMicros: nowMicros)

        case .four:
            let c = centroidOfCurrentTouches()
            if hypot(c.x - threeStart.x, c.y - threeStart.y) > Self.slop {
                multiMoved = true
            }

        case .three:
            let c = centroidOfCurrentTouches()
            let dy = c.y - threeStart.y
            if hypot(c.x - threeStart.x, c.y - threeStart.y) > Self.slop {
                multiMoved = true
            }
            if !threeFired && abs(dy) > Self.threeFingerSwipeThreshold {
                threeFired = true
                out.append(.keyboardVisibility(show: dy < 0))
            }

        default:
            break
        }

        return out
    }

    public func touchUp(id: Int, at point: CGPoint, nowMicros: Int64) -> [ScreenGestureOutput] {
        lift(id: id, at: point, nowMicros: nowMicros, cancelled: false)
    }

    public func touchCancel(id: Int, nowMicros: Int64) -> [ScreenGestureOutput] {
        let point = touches[id]?.last ?? .zero
        return lift(id: id, at: point, nowMicros: nowMicros, cancelled: true)
    }

    public func tick(nowMicros: Int64) -> [ScreenGestureOutput] {
        let elapsedMicros = max(0, nowMicros - now)
        advance(to: nowMicros)
        var out: [ScreenGestureOutput] = []

        if gesture == .one {
            fireHoldIfDue(into: &out, nowMicros: nowMicros)
        }
        if touches.isEmpty {
            flushExpired(into: &out, nowMicros: nowMicros)
            if viewport.isOverscrolled {
                viewport.settle(seconds: Double(elapsedMicros) / 1_000_000.0)
                out.append(.viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect))
            }
        }
        if scrollMomentum != nil {
            stepMomentum(into: &out, nowMicros: nowMicros)
        }
        flushSettledRegion(into: &out, nowMicros: nowMicros)
        return out
    }

    public func reset(nowMicros: Int64) -> [ScreenGestureOutput] {
        advance(to: nowMicros)
        var out: [ScreenGestureOutput] = []
        if gesture == .drag {
            out.append(.pointer(x: trackpad.x, y: trackpad.y, buttons: ScreenPointerButtons.none))
        }
        touches.removeAll()
        touchOrder.removeAll()
        gesture = .none
        oneID = nil
        tapAgain = false
        isHeld = false
        holdAt = nil
        isGrab = false
        pendingClickAt = nil
        dragStartCursor = nil
        dragFelt = false
        twoMode = .undecided
        twoA = nil
        twoB = nil
        twoTap = false
        rightClickAt = nil
        rightClickFocal = nil
        scrollMomentum = nil
        scrollTravel = .zero
        samples.removeAll()
        return out
    }

    public func pinch(factor: CGFloat, focal: CGPoint, nowMicros: Int64? = nil) -> [ScreenGestureOutput] {
        guard !isZoomLocked else { return [] }
        stampMotion(nowMicros)
        defer { motionStamped = true }
        viewport.pinch(factor: factor, focal: focal)
        var out: [ScreenGestureOutput] = [
            .viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect)
        ]
        syncRegion(into: &out)
        return out
    }

    public func pan(_ delta: CGPoint, elastic: Bool = false, nowMicros: Int64? = nil) -> [ScreenGestureOutput] {
        stampMotion(nowMicros)
        defer { motionStamped = true }
        var out: [ScreenGestureOutput] = []
        applyViewportPan(delta, elastic: elastic, into: &out)
        return out
    }

    public func resetZoomToFit() -> [ScreenGestureOutput] {
        magnifier.deactivate()
        let center = CGPoint(x: viewport.viewSize.width / 2.0, y: viewport.viewSize.height / 2.0)
        viewport.zoomTo(1.0, anchor: viewport.toFrame(center), at: center)
        var out: [ScreenGestureOutput] = [
            .viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect)
        ]
        clearPendingRegion()
        if requestedRegion != nil {
            requestedRegion = nil
            out.append(.regionRequest(nil))
        }
        return out
    }

    public func activateMagnifier(atViewPoint point: CGPoint, magnification: CGFloat = 2.5) -> [ScreenGestureOutput] {
        let framePoint = viewport.toFrame(point)
        magnifier.activate(at: framePoint, magnification: magnification, frameSize: viewport.frameSize)
        var out: [ScreenGestureOutput] = []
        syncRegion(into: &out, immediate: true)
        return out
    }

    public func deactivateMagnifier() -> [ScreenGestureOutput] {
        magnifier.deactivate()
        var out: [ScreenGestureOutput] = []
        syncRegion(into: &out, immediate: true)
        return out
    }

    /// MARK: - Private Helpers

    private func advance(to nowMicros: Int64) {
        if nowMicros > now {
            now = nowMicros
        }
    }

    /// `pinch`/`pan` callers that know the time pass it; otherwise the settle timer starts at the next `tick`.
    /// Touch-driven changes are always dated (every touch call advances `now`).
    private func stampMotion(_ nowMicros: Int64?) {
        if let nowMicros {
            advance(to: nowMicros)
            motionStamped = true
        } else {
            motionStamped = false
        }
    }

    private var motionStamped = true

    private func clearPendingRegion() {
        pendingRegion = nil
        regionSettleAt = nil
        regionSettleArmed = false
    }

    private func flushSettledRegion(into out: inout [ScreenGestureOutput], nowMicros: Int64) {
        guard let pending = pendingRegion else { return }
        if regionSettleArmed {
            regionSettleArmed = false
            regionSettleAt = nowMicros + Self.regionSettleMicros
            return
        }
        guard let at = regionSettleAt, nowMicros >= at else { return }
        clearPendingRegion()
        if pending != requestedRegion {
            requestedRegion = pending
            out.append(.regionRequest(pending))
        }
    }

    private func mappedPixel(for viewPoint: CGPoint) -> (x: Int, y: Int) {
        viewport.clampedFramePixel(for: viewPoint) ?? (trackpad.x, trackpad.y)
    }

    private func lift(id: Int, at point: CGPoint, nowMicros: Int64, cancelled: Bool) -> [ScreenGestureOutput] {
        guard var touch = touches.removeValue(forKey: id) else { return [] }
        touchOrder.removeAll { $0 == id }
        advance(to: nowMicros)
        touch.last = point
        var out: [ScreenGestureOutput] = []

        if gesture == .two && (id == twoA || id == twoB) {
            endTwo(nowMicros: nowMicros, cancelled: cancelled)
        }

        if !touches.isEmpty {
            if id == oneID && gesture == .drag {
                out.append(.pointer(x: trackpad.x, y: trackpad.y, buttons: ScreenPointerButtons.none))
            }
            if id == oneID && gesture != .three && gesture != .four {
                gesture = .ignored
            }
            return out
        }

        let finishedGesture = gesture
        gesture = .none
        oneID = nil
        let quick = (nowMicros - touch.startedAt) < Self.tapMaxMicros
        if finishedGesture == .one {
            fireHoldIfDue(into: &out, nowMicros: nowMicros)
        }
        let held = isHeld
        isHeld = false
        holdAt = nil
        isGrab = false

        if cancelled {
            if finishedGesture == .drag {
                out.append(.pointer(x: trackpad.x, y: trackpad.y, buttons: ScreenPointerButtons.none))
            }
            tapAgain = false
            return out
        }

        switch finishedGesture {
        case .one where held:
            flushRightClick(into: &out)
            if mode == .directTouch {
                let px = mappedPixel(for: point)
                trackpad.moveTo(x: CGFloat(px.x), y: CGFloat(px.y))
            }
            emitRightClick(atX: trackpad.x, y: trackpad.y, into: &out)

        case .one:
            flushRightClick(into: &out)
            if mode == .directTouch {
                if quick {
                    let px = mappedPixel(for: point)
                    trackpad.moveTo(x: CGFloat(px.x), y: CGFloat(px.y))
                    emitClick(atX: px.x, y: px.y, button: ScreenPointerButtons.left, haptic: true, into: &out)
                }
            } else {
                if tapAgain {
                    tapAgain = false
                    pendingClickAt = nil
                    emitClick(atX: trackpad.x, y: trackpad.y, button: ScreenPointerButtons.left, haptic: true, into: &out)
                    if quick {
                        emitClick(atX: trackpad.x, y: trackpad.y, button: ScreenPointerButtons.left, haptic: false, into: &out)
                    }
                } else if quick {
                    pendingClickAt = nowMicros + Self.doubleTapWindowMicros
                }
            }

        case .drag:
            let totalTravel = hypot(touch.last.x - touch.down.x, touch.last.y - touch.down.y)
            if mode == .trackpad, quick, totalTravel <= Self.tapJitter, let start = dragStartCursor {
                trackpad.moveTo(x: CGFloat(start.x), y: CGFloat(start.y))
                out.append(.pointer(x: start.x, y: start.y, buttons: ScreenPointerButtons.left))
                out.append(.pointer(x: start.x, y: start.y, buttons: ScreenPointerButtons.none))
                emitClick(atX: start.x, y: start.y, button: ScreenPointerButtons.left, haptic: true, into: &out)
            } else {
                out.append(.pointer(x: trackpad.x, y: trackpad.y, buttons: ScreenPointerButtons.none))
            }
            dragStartCursor = nil

        case .four where !multiMoved && (nowMicros - multiStartAt) < Self.multiTapMaxMicros:
            out.append(.toggleControls)

        case .three where !multiMoved && !threeFired && (nowMicros - multiStartAt) < Self.multiTapMaxMicros:
            emitClick(atX: trackpad.x, y: trackpad.y, button: ScreenPointerButtons.middle, haptic: true, into: &out)

        case .ignored where twoTap:
            twoTap = false
            if mode == .directTouch {
                let px = mappedPixel(for: lastCentroid)
                trackpad.moveTo(x: CGFloat(px.x), y: CGFloat(px.y))
                emitRightClick(atX: px.x, y: px.y, into: &out)
            } else if rightClickAt != nil, let focal = rightClickFocal {
                if !isZoomLocked {
                    viewport.toggleZoom(focal: focal)
                    out.append(.viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect))
                    syncRegion(into: &out)
                }
                rightClickAt = nil
                rightClickFocal = nil
            } else {
                rightClickAt = nowMicros + Self.doubleTapWindowMicros
                rightClickFocal = lastCentroid
            }

        default:
            flushRightClick(into: &out)
        }

        if finishedGesture != .one {
            tapAgain = false
        }
        return out
    }

    private func flushExpired(into out: inout [ScreenGestureOutput], nowMicros: Int64) {
        if let at = pendingClickAt, nowMicros >= at {
            pendingClickAt = nil
            emitClick(atX: trackpad.x, y: trackpad.y, button: ScreenPointerButtons.left, haptic: true, into: &out)
        }
        if let at = rightClickAt, nowMicros >= at {
            flushRightClick(into: &out)
        }
    }

    private func flushRightClick(into out: inout [ScreenGestureOutput]) {
        guard rightClickAt != nil else { return }
        rightClickAt = nil
        rightClickFocal = nil
        emitRightClick(atX: trackpad.x, y: trackpad.y, into: &out)
    }

    private func emitRightClick(atX x: Int, y: Int, into out: inout [ScreenGestureOutput]) {
        out.append(.pointer(x: x, y: y, buttons: ScreenPointerButtons.none))
        out.append(.pointer(x: x, y: y, buttons: ScreenPointerButtons.right))
        out.append(.pointer(x: x, y: y, buttons: ScreenPointerButtons.none))
        out.append(.haptic(.medium))
    }

    private func emitClick(
        atX x: Int,
        y: Int,
        button: Int,
        haptic: Bool,
        into out: inout [ScreenGestureOutput]
    ) {
        out.append(.pointer(x: x, y: y, buttons: button))
        out.append(.pointer(x: x, y: y, buttons: ScreenPointerButtons.none))
        if haptic {
            out.append(.haptic(.light))
        }
    }

    private func fireHoldIfDue(into out: inout [ScreenGestureOutput], nowMicros: Int64) {
        guard !isHeld, let holdAt, nowMicros >= holdAt else { return }
        isHeld = true
        out.append(.haptic(.medium))
    }

    private func dragTrackpad(delta: CGPoint, touch: ActiveTouch, into out: inout [ScreenGestureOutput]) {
        let moved = hypot(touch.last.x - touch.down.x, touch.last.y - touch.down.y)
        if !dragFelt && moved > Self.tapJitter {
            dragFelt = true
            out.append(.haptic(.medium))
        }
        moveTrackpadCursor(delta: delta, buttons: ScreenPointerButtons.left, into: &out)
    }

    private func moveTrackpadCursor(delta: CGPoint, buttons: Int, into out: inout [ScreenGestureOutput]) {
        let speedPtPerSec = currentVelocity().speed
        let accelGain: CGFloat
        if isGrab {
            accelGain = 1.0
        } else {
            let normalized = min(1.0, max(0.0, (speedPtPerSec - 100.0) / 1100.0))
            accelGain = 1.0 + 2.0 * normalized
        }
        let scale = max(0.0001, viewport.scale)
        let multiplier = ((isGrab ? 1.0 : trackpadSpeed) * accelGain) / scale
        let pos = trackpad.move(dx: delta.x * multiplier, dy: delta.y * multiplier, gain: 1.0)
        out.append(.pointer(x: pos.x, y: pos.y, buttons: buttons))
        followFramePointIfZoomed(CGPoint(x: CGFloat(pos.x), y: CGFloat(pos.y)), into: &out)
    }

    private func followFramePointIfZoomed(_ framePoint: CGPoint, into out: inout [ScreenGestureOutput]) {
        guard viewport.zoom > 1.0 else { return }
        let beforeOrigin = viewport.origin
        viewport.follow(framePoint, margin: Self.edgeFollowMargin)
        if viewport.origin != beforeOrigin {
            out.append(.viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect))
            syncRegion(into: &out)
        }
    }

    private func applyViewportPan(_ delta: CGPoint, elastic: Bool, into out: inout [ScreenGestureOutput]) {
        viewport.pan(delta, elastic: elastic)
        out.append(.viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect))
        syncRegion(into: &out)
    }

    /// Called after every viewport change. The magnifier lens asks at once; a pinch/pan/zoom viewport only once
    /// it has been still for `regionSettleMicros` (each change restarts the wait), emitted from `tick`.
    private func syncRegion(into out: inout [ScreenGestureOutput], immediate: Bool = false) {
        if magnifier.isActive && viewport.frameSize.width > 0 && viewport.frameSize.height > 0 {
            let src = magnifier.sourceRegionInFrame(frameSize: viewport.frameSize)
            let wanted: CGRect? = (src.width > 0 && src.height > 0) ? src : nil
            clearPendingRegion()
            if wanted != requestedRegion {
                requestedRegion = wanted
                out.append(.regionRequest(wanted))
            }
            return
        }
        let wanted = ScreenRegionPolicy.wantedRegion(
            zoom: viewport.zoom,
            visible: viewport.visibleFrameRect,
            frame: viewport.frameSize,
            current: requestedRegion
        )
        guard wanted != requestedRegion else {
            // Hysteresis holds (or the viewport came back): nothing to ask for.
            clearPendingRegion()
            return
        }
        if immediate {
            clearPendingRegion()
            requestedRegion = wanted
            out.append(.regionRequest(wanted))
            return
        }
        pendingRegion = .some(wanted)
        if motionStamped {
            regionSettleAt = now + Self.regionSettleMicros
            regionSettleArmed = false
        } else {
            regionSettleAt = nil
            regionSettleArmed = true
        }
    }

    private func currentVelocity() -> (vector: CGPoint, speed: CGFloat) {
        guard samples.count >= 2, let latest = samples.last else { return (.zero, 0) }
        var reference = samples[0]
        for sample in samples.reversed() where sample.at <= latest.at - Self.velocityWindowMicros {
            reference = sample
            break
        }
        samples.removeAll { $0.at < latest.at - 4 * Self.velocityWindowMicros }
        let dt = Double(latest.at - reference.at) / 1_000_000.0
        guard dt > 0 else { return (.zero, 0) }
        let vx = (latest.point.x - reference.point.x) / CGFloat(dt)
        let vy = (latest.point.y - reference.point.y) / CGFloat(dt)
        return (CGPoint(x: vx, y: vy), hypot(vx, vy))
    }

    private func centroidOfCurrentTouches() -> CGPoint {
        guard !touches.isEmpty else { return .zero }
        var sx: CGFloat = 0
        var sy: CGFloat = 0
        for t in touches.values {
            sx += t.last.x
            sy += t.last.y
        }
        let n = CGFloat(touches.count)
        return CGPoint(x: sx / n, y: sy / n)
    }

    private func twoGeometry() -> (centroid: CGPoint, spread: CGFloat)? {
        guard let aID = twoA, let bID = twoB,
              let a = touches[aID]?.last,
              let b = touches[bID]?.last else { return nil }
        let centroid = CGPoint(x: (a.x + b.x) / 2.0, y: (a.y + b.y) / 2.0)
        let spread = hypot(a.x - b.x, a.y - b.y)
        return (centroid, spread)
    }

    private func startTwo(into out: inout [ScreenGestureOutput], nowMicros: Int64) {
        if tapAgain {
            tapAgain = false
            if pendingClickAt != nil {
                pendingClickAt = nil
                emitClick(atX: trackpad.x, y: trackpad.y, button: ScreenPointerButtons.left, haptic: true, into: &out)
            }
        }
        isHeld = false
        holdAt = nil
        isGrab = false
        let ids = touchOrder.filter { touches[$0] != nil }
        guard ids.count >= 2 else { return }
        twoA = ids[0]
        twoB = ids[1]
        gesture = .two
        twoMode = .undecided
        twoTap = false
        twoStartedAt = touches[ids[0]]?.startedAt ?? nowMicros
        if let geom = twoGeometry() {
            twoStartCentroid = geom.centroid
            lastCentroid = geom.centroid
            twoStartSpread = geom.spread
            pinchStartZoom = viewport.zoom
            pinchAnchor = viewport.toFrame(geom.centroid)
            samples = [(nowMicros, geom.centroid)]
        }
        scrollTravel = .zero
        lastMoveAt = nowMicros
    }

    private func moveTwo(into out: inout [ScreenGestureOutput], nowMicros: Int64) {
        guard let geom = twoGeometry() else { return }
        let c = geom.centroid
        let spread = geom.spread
        samples.append((nowMicros, c))
        lastMoveAt = nowMicros

        if twoMode == .undecided {
            let travel = hypot(c.x - twoStartCentroid.x, c.y - twoStartCentroid.y)
            let stretch = abs(spread - twoStartSpread)
            if !isZoomLocked && stretch > max(16.0, twoStartSpread * Self.pinchStartRatio) && stretch > travel {
                twoMode = .pinch
            } else if travel > Self.scrollStart && travel >= stretch {
                twoMode = .scroll
                if mode == .directTouch {
                    let px = mappedPixel(for: twoStartCentroid)
                    trackpad.moveTo(x: CGFloat(px.x), y: CGFloat(px.y))
                }
                let gain = scrollGain()
                scrollTravel = CGPoint(
                    x: (c.x - twoStartCentroid.x) * gain,
                    y: (c.y - twoStartCentroid.y) * gain
                )
                lastCentroid = c
                emitScrollSteps(into: &out)
                return
            }
        }

        switch twoMode {
        case .pinch where twoStartSpread > 0:
            viewport.zoomTo(
                pinchStartZoom * spread / twoStartSpread,
                anchor: pinchAnchor,
                at: c
            )
            out.append(.viewportChanged(zoom: viewport.zoom, visibleFrameRect: viewport.visibleFrameRect))
            syncRegion(into: &out)

        case .scroll:
            let gain = scrollGain()
            scrollTravel.x += (c.x - lastCentroid.x) * gain
            scrollTravel.y += (c.y - lastCentroid.y) * gain
            emitScrollSteps(into: &out)

        default:
            break
        }
        lastCentroid = c
    }

    private func scrollGain(forSpeed speedOverride: CGFloat? = nil) -> CGFloat {
        let v = speedOverride ?? currentVelocity().speed
        let normalized = min(1.0, max(0.0, (v - 400.0) / 1600.0))
        return 1.0 + 3.0 * normalized
    }

    private func emitScrollSteps(into out: inout [ScreenGestureOutput]) {
        let sx = Int((scrollTravel.x / Self.scrollStep).rounded(.towardZero))
        let sy = Int((scrollTravel.y / Self.scrollStep).rounded(.towardZero))
        guard sx != 0 || sy != 0 else { return }
        scrollTravel.x -= CGFloat(sx) * Self.scrollStep
        scrollTravel.y -= CGFloat(sy) * Self.scrollStep
        out.append(.scroll(x: trackpad.x, y: trackpad.y, dx: -sx, dy: -sy))
    }

    private func endTwo(nowMicros: Int64, cancelled: Bool) {
        if cancelled {
            twoMode = .undecided
            gesture = .ignored
            return
        }
        switch twoMode {
        case .undecided:
            twoTap = (nowMicros - twoStartedAt) < Self.tapMaxMicros
        case .scroll:
            let vel = currentVelocity()
            if vel.speed > Self.momentumMinSpeed && (nowMicros - lastMoveAt) <= 80_000 {
                scrollMomentum = vel.vector
                momentumAt = nowMicros
            }
        case .pinch:
            break
        }
        gesture = .ignored
    }

    private func stepMomentum(into out: inout [ScreenGestureOutput], nowMicros: Int64) {
        guard let vel = scrollMomentum else { return }
        let dt = Double(nowMicros - momentumAt) / 1_000_000.0
        momentumAt = nowMicros
        guard dt > 0 else { return }
        let speed = hypot(vel.x, vel.y)
        let gain = scrollGain(forSpeed: speed)
        scrollTravel.x += vel.x * CGFloat(dt) * gain
        scrollTravel.y += vel.y * CGFloat(dt) * gain
        emitScrollSteps(into: &out)

        let decay = CGFloat(exp(-dt / Self.momentumTauSeconds))
        let next = CGPoint(x: vel.x * decay, y: vel.y * decay)
        if hypot(next.x, next.y) < Self.momentumStopSpeed {
            scrollMomentum = nil
            scrollTravel = .zero
        } else {
            scrollMomentum = next
        }
    }
}
