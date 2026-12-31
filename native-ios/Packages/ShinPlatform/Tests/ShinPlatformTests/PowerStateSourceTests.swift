import Foundation
import ShinKit
import XCTest
@testable import ShinPlatform

final class PowerStateSourceTests: XCTestCase {
    private final class State: @unchecked Sendable {
        private let lock = NSLock()
        private var value: (isLowPowerMode: Bool, thermalState: PowerThermalState) = (false, .nominal)
        var snapshot: (isLowPowerMode: Bool, thermalState: PowerThermalState) {
            get { lock.withLock { value } }
            set { lock.withLock { value = newValue } }
        }
    }

    private final class FakePath: NetworkPathCostMonitoring, @unchecked Sendable {
        private let lock = NSLock()
        private var handler: (@Sendable (Bool, Bool) -> Void)?
        private(set) var started = 0
        private(set) var cancelled = 0
        func start(queue: DispatchQueue, handler: @escaping @Sendable (Bool, Bool) -> Void) {
            lock.withLock { started += 1; self.handler = handler }
        }
        func cancel() { lock.withLock { cancelled += 1 } }
        func emit(expensive: Bool, constrained: Bool) {
            let handler = lock.withLock { self.handler }
            handler?(expensive, constrained)
        }
    }

    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [PowerStateSnapshot] = []
        func add(_ item: PowerStateSnapshot) { lock.withLock { items.append(item) } }
        var all: [PowerStateSnapshot] { lock.withLock { items } }
    }

    private struct Rig {
        let center = NotificationCenter()
        let state = State()
        let path = FakePath()
        let source: ProcessInfoPowerStateSource

        init() {
            let state = self.state
            source = ProcessInfoPowerStateSource(
                notificationCenter: center,
                readProcessState: { state.snapshot },
                pathMonitor: path)
        }
    }

    func testInitialSnapshotReadsProcessState() {
        let state = State()
        state.snapshot = (true, .fair)
        let source = ProcessInfoPowerStateSource(
            notificationCenter: NotificationCenter(), readProcessState: { state.snapshot }, pathMonitor: FakePath())
        XCTAssertEqual(source.current, PowerStateSnapshot(isLowPowerMode: true, thermalState: .fair))
    }

    func testPowerStateNotificationPublishesLowPowerMode() {
        let rig = Rig()
        let log = Log()
        _ = rig.source.observe { log.add($0) }
        rig.state.snapshot = (true, .nominal)
        rig.center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        XCTAssertEqual(rig.source.current.isLowPowerMode, true)
        XCTAssertEqual(log.all, [PowerStateSnapshot(isLowPowerMode: true)])
    }

    func testThermalNotificationPublishesThermalState() {
        let rig = Rig()
        let log = Log()
        _ = rig.source.observe { log.add($0) }
        rig.state.snapshot = (false, .serious)
        rig.center.post(name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
        XCTAssertEqual(rig.source.current.thermalState, .serious)
        XCTAssertEqual(log.all.count, 1)
    }

    func testPathChangesPublishExpensiveAndConstrained() {
        let rig = Rig()
        let log = Log()
        _ = rig.source.observe { log.add($0) }
        rig.path.emit(expensive: true, constrained: false)
        rig.path.emit(expensive: true, constrained: true)
        XCTAssertEqual(rig.source.current, PowerStateSnapshot(isExpensiveNetwork: true, isConstrainedNetwork: true))
        XCTAssertEqual(log.all.count, 2)
    }

    func testUnchangedStateIsNotRepublished() {
        let rig = Rig()
        let log = Log()
        _ = rig.source.observe { log.add($0) }
        rig.center.post(name: .NSProcessInfoPowerStateDidChange, object: nil)
        rig.path.emit(expensive: false, constrained: false)
        XCTAssertTrue(log.all.isEmpty)
    }

    func testCancelStopsDelivery() {
        let rig = Rig()
        let log = Log()
        let stop = rig.source.observe { log.add($0) }
        stop()
        rig.path.emit(expensive: true, constrained: false)
        XCTAssertTrue(log.all.isEmpty)
        XCTAssertEqual(rig.source.current.isExpensiveNetwork, true)
    }

    func testPathMonitorStartsOnceAndCancelsOnRelease() {
        let path = FakePath()
        var source: ProcessInfoPowerStateSource? = ProcessInfoPowerStateSource(
            notificationCenter: NotificationCenter(), readProcessState: { (false, .nominal) }, pathMonitor: path)
        XCTAssertEqual(path.started, 1)
        XCTAssertEqual(path.cancelled, 0)
        source = nil
        XCTAssertEqual(path.cancelled, 1)
        _ = source
    }

    func testThermalMappingCoversEveryProcessInfoState() {
        XCTAssertEqual(PowerThermalState(.nominal), .nominal)
        XCTAssertEqual(PowerThermalState(.fair), .fair)
        XCTAssertEqual(PowerThermalState(.serious), .serious)
        XCTAssertEqual(PowerThermalState(.critical), .critical)
    }

    func testDefaultSourceBuildsWithTheRealProcessAndPathMonitor() {
        let source = ProcessInfoPowerStateSource()
        XCTAssertEqual(source.current.isLowPowerMode, ProcessInfo.processInfo.isLowPowerModeEnabled)
        XCTAssertEqual(source.current.thermalState, PowerThermalState(ProcessInfo.processInfo.thermalState))
    }
}
