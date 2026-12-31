import Foundation
import Network
import ShinKit

/// Reports whether the current network path is expensive (cellular, hotspot) or constrained (Low Data Mode).
public protocol NetworkPathCostMonitoring: Sendable {
    func start(queue: DispatchQueue, handler: @escaping @Sendable (_ isExpensive: Bool, _ isConstrained: Bool) -> Void)
    func cancel()
}

/// `NWPathMonitor` as a `NetworkPathCostMonitoring`.
public final class NWPathCostMonitor: NetworkPathCostMonitoring, @unchecked Sendable {
    private let monitor = NWPathMonitor()

    public init() {}

    public func start(queue: DispatchQueue, handler: @escaping @Sendable (Bool, Bool) -> Void) {
        monitor.pathUpdateHandler = { path in
            handler(path.isExpensive, path.isConstrained)
        }
        monitor.start(queue: queue)
    }

    public func cancel() {
        monitor.cancel()
    }
}

extension PowerThermalState {
    public init(_ state: ProcessInfo.ThermalState) {
        switch state {
        case .nominal: self = .nominal
        case .fair: self = .fair
        case .serious: self = .serious
        case .critical: self = .critical
        @unknown default: self = .serious
        }
    }
}

/// The real `PowerStateSource`: Low Power Mode and thermal state from `ProcessInfo`, network cost from
/// `NWPathMonitor` on a utility queue. Handlers run on whichever thread posted the change and only see real changes.
public final class ProcessInfoPowerStateSource: PowerStateSource, @unchecked Sendable {
    public typealias ProcessState = (isLowPowerMode: Bool, thermalState: PowerThermalState)

    private let lock = NSLock()
    private var snapshot: PowerStateSnapshot
    private var handlers: [Int: @Sendable (PowerStateSnapshot) -> Void] = [:]
    private var nextID = 0
    private let readProcessState: @Sendable () -> ProcessState
    private let notificationCenter: NotificationCenter
    private let pathMonitor: any NetworkPathCostMonitoring
    private var tokens: [any NSObjectProtocol] = []

    public init(
        notificationCenter: NotificationCenter = .default,
        readProcessState: @escaping @Sendable () -> ProcessState = {
            (ProcessInfo.processInfo.isLowPowerModeEnabled, PowerThermalState(ProcessInfo.processInfo.thermalState))
        },
        pathMonitor: (any NetworkPathCostMonitoring)? = nil,
        queue: DispatchQueue = DispatchQueue(label: "app.shinphony.power-state", qos: .utility)
    ) {
        self.notificationCenter = notificationCenter
        self.readProcessState = readProcessState
        let monitor = pathMonitor ?? NWPathCostMonitor()
        self.pathMonitor = monitor
        let initial = readProcessState()
        snapshot = PowerStateSnapshot(isLowPowerMode: initial.isLowPowerMode, thermalState: initial.thermalState)

        let refresh: @Sendable (Notification) -> Void = { [weak self] _ in self?.refreshProcessState() }
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            tokens.append(notificationCenter.addObserver(forName: name, object: nil, queue: nil, using: refresh))
        }
        monitor.start(queue: queue) { [weak self] expensive, constrained in
            self?.apply { $0.isExpensiveNetwork = expensive; $0.isConstrainedNetwork = constrained }
        }
    }

    deinit {
        tokens.forEach(notificationCenter.removeObserver)
        pathMonitor.cancel()
    }

    public var current: PowerStateSnapshot { lock.withLock { snapshot } }

    public func observe(_ handler: @escaping @Sendable (PowerStateSnapshot) -> Void) -> @Sendable () -> Void {
        let id = lock.withLock { () -> Int in
            nextID += 1
            handlers[nextID] = handler
            return nextID
        }
        return { [weak self] in
            guard let self else { return }
            lock.withLock { _ = handlers.removeValue(forKey: id) }
        }
    }

    private func refreshProcessState() {
        let state = readProcessState()
        apply { $0.isLowPowerMode = state.isLowPowerMode; $0.thermalState = state.thermalState }
    }

    private func apply(_ change: (inout PowerStateSnapshot) -> Void) {
        let delivery: (PowerStateSnapshot, [@Sendable (PowerStateSnapshot) -> Void])? = lock.withLock {
            var next = snapshot
            change(&next)
            guard next != snapshot else { return nil }
            snapshot = next
            return (next, Array(handlers.values))
        }
        guard let (next, targets) = delivery else { return }
        targets.forEach { $0(next) }
    }
}
