import Foundation

public struct FlingCurve: Equatable {
    public static let decayPerSecond = 4.0
    public static let stopVelocity = 20.0
    public static let maxVelocity = 8000.0
    public static let maxDuration = 2.0

    public let velocity: Double
    public let duration: Double

    public init(velocity: Double) {
        let clamped = velocity.isFinite ? min(max(velocity, -Self.maxVelocity), Self.maxVelocity) : 0
        self.velocity = clamped
        if abs(clamped) <= Self.stopVelocity {
            duration = 0
        } else {
            duration = min(log(abs(clamped) / Self.stopVelocity) / Self.decayPerSecond, Self.maxDuration)
        }
    }

    public func offset(at time: Double) -> Double {
        let t = min(max(time, 0), duration)
        return velocity * (1 - exp(-Self.decayPerSecond * t)) / Self.decayPerSecond
    }

    public func isDone(at time: Double) -> Bool {
        time >= duration
    }
}

public final class TouchScroller {
    public static let touchSlop = 18.0
    public static let minFlingVelocity = 50.0
    public static let redrawTimeout = 1.5

    public var onScroll: ((Int) -> Void)?
    public var coalescesUntilOutput: Bool

    private var dispatcher: WheelScrollDispatcher
    private var dragStartOffset = 0.0
    private var fling: (curve: FlingCurve, startTime: Double, startOffset: Double)?
    private var awaitingRedrawSince: Double?

    public init(lineHeight: Double, coalescesUntilOutput: Bool = false) {
        dispatcher = WheelScrollDispatcher(lineHeight: lineHeight)
        self.coalescesUntilOutput = coalescesUntilOutput
    }

    public var lineHeight: Double {
        get { dispatcher.lineHeight }
        set { dispatcher.lineHeight = newValue }
    }

    public var isFlinging: Bool { fling != nil }

    public var needsFrames: Bool {
        if fling != nil { return true }
        if coalescesUntilOutput { return dispatcher.takeAllPreview != 0 }
        return dispatcher.pendingEvents != 0
    }

    public func touchDown(at time: Double) {
        if fling != nil {
            fling = nil
            dispatcher.resetTo(dispatcher.dispatchedOffset)
        }
        dragStartOffset = dispatcher.targetOffset
    }

    public func dragChanged(translationY: Double) {
        dispatcher.moveTo(dragStartOffset - translationY)
        if coalescesUntilOutput { dispatcher.dropBacklogBeyond(WheelScrollDispatcher.maxMomentumEvents) }
    }

    public func dragEnded(velocityY: Double, at time: Double) {
        let travel = dispatcher.targetOffset - dragStartOffset
        guard abs(travel) >= Self.touchSlop else { return }
        let offsetVelocity = -velocityY
        guard abs(offsetVelocity) >= Self.minFlingVelocity, (offsetVelocity > 0) == (travel > 0) else { return }
        let velocity = offsetVelocity * dispatcher.tickDistance / dispatcher.lineHeight
        fling = (FlingCurve(velocity: velocity), time, dispatcher.targetOffset)
    }

    public func outputArrived() {
        awaitingRedrawSince = nil
    }

    public func frame(at time: Double) {
        advanceFling(at: time)
        flush(at: time)
    }

    public func reset() {
        dispatcher.reset()
        fling = nil
        awaitingRedrawSince = nil
        dragStartOffset = 0
    }

    private func advanceFling(at time: Double) {
        guard let active = fling else { return }
        let elapsed = time - active.startTime
        var next = active.startOffset + active.curve.offset(at: elapsed)
        var capped = false
        if coalescesUntilOutput {
            let limit = dispatcher.tickDistance * Double(WheelScrollDispatcher.maxMomentumEvents)
            if abs(next - active.startOffset) >= limit {
                next = active.startOffset + (next < active.startOffset ? -limit : limit)
                capped = true
            }
        }
        dispatcher.moveTo(next)
        if coalescesUntilOutput { dispatcher.dropBacklogBeyond(WheelScrollDispatcher.maxMomentumEvents) }
        if capped || active.curve.isDone(at: elapsed) { fling = nil }
    }

    private func flush(at time: Double) {
        if coalescesUntilOutput {
            if let since = awaitingRedrawSince {
                guard time - since >= Self.redrawTimeout else { return }
                awaitingRedrawSince = nil
            }
            let events = dispatcher.takeAll()
            guard events != 0 else { return }
            awaitingRedrawSince = time
            onScroll?(events)
            return
        }
        let events = dispatcher.takeFrame()
        if events != 0 { onScroll?(events) }
    }
}

extension WheelScrollDispatcher {
    var takeAllPreview: Int {
        var copy = self
        return copy.takeAll()
    }
}
