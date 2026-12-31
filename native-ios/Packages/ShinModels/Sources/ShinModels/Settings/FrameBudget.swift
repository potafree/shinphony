import ShinKit

/// A preferred display-link frame-rate range in hertz.
public struct FrameRateRangeSpec: Equatable, Sendable {
    public let minimum: Float
    public let maximum: Float
    public let preferred: Float

    public init(minimum: Float, maximum: Float, preferred: Float) {
        self.minimum = minimum
        self.maximum = maximum
        self.preferred = preferred
    }
}

/// Why a terminal surface needs frames right now.
public enum FrameDemand: Hashable, Sendable, CaseIterable {
    case none
    case blink
    case partialOutput
    case output
    case scrollDecelerating
    case scrollActive
    case overlay
}

/// Chooses the display-link range for what the terminal is doing right now. Pure: the same demands, setting and
/// power state always give the same range. `nil` means pause the display link.
public enum FrameBudget {
    public static func range(
        for demands: Set<FrameDemand>, setting: TerminalFrameRateSetting, power: PowerStateSnapshot
    ) -> FrameRateRangeSpec? {
        guard let demand = dominant(demands) else { return nil }
        let constrained = power.isPowerConstrained
        let lowPower = power.isLowPowerMode

        let base: FrameRateRangeSpec
        var powerCap: Float?
        switch demand {
        case .none:
            return nil
        case .scrollActive:
            base = FrameRateRangeSpec(minimum: 80, maximum: 120, preferred: 120)
            powerCap = constrained ? 60 : nil
        case .scrollDecelerating:
            base = FrameRateRangeSpec(minimum: 40, maximum: 60, preferred: 60)
        case .output, .overlay:
            base = FrameRateRangeSpec(minimum: 30, maximum: 60, preferred: 60)
            powerCap = constrained ? 30 : nil
        case .partialOutput:
            if lowPower { return nil }
            base = FrameRateRangeSpec(minimum: 15, maximum: 30, preferred: 30)
        case .blink:
            if lowPower { return nil }
            base = FrameRateRangeSpec(minimum: 10, maximum: 24, preferred: 10)
        }

        let cap = [setting.framesPerSecond.map(Float.init), powerCap].compactMap { $0 }.min()
        return clamped(base, to: cap)
    }

    /// The most demanding reason wins; a quieter one never lowers it.
    private static func dominant(_ demands: Set<FrameDemand>) -> FrameDemand? {
        let order: [FrameDemand] = [.scrollActive, .scrollDecelerating, .output, .overlay, .partialOutput, .blink]
        return order.first(where: demands.contains)
    }

    private static func clamped(_ spec: FrameRateRangeSpec, to cap: Float?) -> FrameRateRangeSpec {
        guard let cap else { return spec }
        let maximum = min(spec.maximum, cap)
        return FrameRateRangeSpec(
            minimum: min(spec.minimum, maximum), maximum: maximum, preferred: min(spec.preferred, maximum))
    }
}
