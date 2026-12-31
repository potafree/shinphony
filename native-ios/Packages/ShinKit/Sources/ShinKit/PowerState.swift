import Foundation

/// The device thermal level, ordered from coolest to hottest. Mirrors `ProcessInfo.ThermalState` without importing it.
public enum PowerThermalState: Int, Sendable, Hashable, Comparable, CaseIterable {
    case nominal
    case fair
    case serious
    case critical

    public static func < (lhs: PowerThermalState, rhs: PowerThermalState) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

/// What the device says about power and network cost right now. Logic packages read it to scale back work.
public struct PowerStateSnapshot: Equatable, Sendable {
    public var isLowPowerMode: Bool
    public var thermalState: PowerThermalState
    public var isExpensiveNetwork: Bool
    public var isConstrainedNetwork: Bool

    public init(
        isLowPowerMode: Bool = false,
        thermalState: PowerThermalState = .nominal,
        isExpensiveNetwork: Bool = false,
        isConstrainedNetwork: Bool = false
    ) {
        self.isLowPowerMode = isLowPowerMode
        self.thermalState = thermalState
        self.isExpensiveNetwork = isExpensiveNetwork
        self.isConstrainedNetwork = isConstrainedNetwork
    }

    /// Plugged-in-like conditions: no Low Power Mode, cool device, ordinary network.
    public static let nominal = PowerStateSnapshot()

    /// Low Power Mode is on, or the device is at `serious` heat or worse.
    public var isPowerConstrained: Bool {
        isLowPowerMode || thermalState >= .serious
    }
}

/// The app's source of power state. Production is `ShinPlatform.ProcessInfoPowerStateSource`; tests use
/// `ShinKitTesting.FakePowerStateSource`.
public protocol PowerStateSource: Sendable {
    var current: PowerStateSnapshot { get }

    /// Calls `handler` with the new snapshot after every change. The returned closure stops the observation.
    func observe(_ handler: @escaping @Sendable (PowerStateSnapshot) -> Void) -> @Sendable () -> Void
}
