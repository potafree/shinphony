import ShinKit
import ShinKitTesting
import XCTest

final class PowerStateTests: XCTestCase {
    func testThermalStatesAreOrdered() {
        XCTAssertLessThan(PowerThermalState.nominal, .fair)
        XCTAssertLessThan(PowerThermalState.fair, .serious)
        XCTAssertLessThan(PowerThermalState.serious, .critical)
        XCTAssertEqual(PowerThermalState.allCases.count, 4)
    }

    func testNominalSnapshotIsNotConstrained() {
        XCTAssertFalse(PowerStateSnapshot.nominal.isPowerConstrained)
        XCTAssertEqual(PowerStateSnapshot.nominal, PowerStateSnapshot(isLowPowerMode: false, thermalState: .nominal))
    }

    func testLowPowerModeOrSeriousHeatConstrains() {
        XCTAssertTrue(PowerStateSnapshot(isLowPowerMode: true).isPowerConstrained)
        XCTAssertFalse(PowerStateSnapshot(thermalState: .fair).isPowerConstrained)
        XCTAssertTrue(PowerStateSnapshot(thermalState: .serious).isPowerConstrained)
        XCTAssertTrue(PowerStateSnapshot(thermalState: .critical).isPowerConstrained)
    }

    func testFakeDeliversChangesAndStopsAfterCancel() {
        let fake = FakePowerStateSource()
        let box = Box()
        let stop = fake.observe { box.append($0) }
        XCTAssertEqual(fake.observerCount, 1)
        fake.update { $0.isLowPowerMode = true }
        XCTAssertEqual(fake.current.isLowPowerMode, true)
        stop()
        XCTAssertEqual(fake.observerCount, 0)
        fake.set(.nominal)
        XCTAssertEqual(box.values, [PowerStateSnapshot(isLowPowerMode: true)])
    }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [PowerStateSnapshot] = []
    func append(_ value: PowerStateSnapshot) { lock.withLock { stored.append(value) } }
    var values: [PowerStateSnapshot] { lock.withLock { stored } }
}
