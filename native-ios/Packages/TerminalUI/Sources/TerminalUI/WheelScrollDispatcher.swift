import Foundation

public struct WheelScrollDispatcher {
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
        return ticks.signum() * min(abs(ticks), Self.maxEventsPerFrame)
    }

    public mutating func takeFrame() -> Int {
        let events = pendingEvents
        dispatchedOffset += tickDistance * Double(events)
        return events
    }

    public mutating func takeAll(maxEvents: Int = maxMomentumEvents) -> Int {
        let ticks = dueTicks
        guard ticks != 0 else { return 0 }
        let events = ticks.signum() * min(abs(ticks), maxEvents)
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
