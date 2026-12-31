import ShinKit
import XCTest
@testable import ShinModels

final class FrameBudgetTests: XCTestCase {
    private let nominal = PowerStateSnapshot.nominal
    private let lowPower = PowerStateSnapshot(isLowPowerMode: true)
    private let hot = PowerStateSnapshot(thermalState: .serious)

    private func spec(_ min: Float, _ max: Float, _ preferred: Float) -> FrameRateRangeSpec {
        FrameRateRangeSpec(minimum: min, maximum: max, preferred: preferred)
    }

    private func range(
        _ demands: Set<FrameDemand>, _ setting: TerminalFrameRateSetting = .auto, _ power: PowerStateSnapshot? = nil
    ) -> FrameRateRangeSpec? {
        FrameBudget.range(for: demands, setting: setting, power: power ?? nominal)
    }

    func testNoDemandPausesTheDisplayLink() {
        XCTAssertNil(range([]))
        XCTAssertNil(range([.none]))
    }

    func testScrollActiveRunsAtFullRate() {
        XCTAssertEqual(range([.scrollActive]), spec(80, 120, 120))
    }

    func testScrollDeceleratingTail() {
        XCTAssertEqual(range([.scrollDecelerating]), spec(40, 60, 60))
    }

    func testOutputAndOverlayRunAt60() {
        XCTAssertEqual(range([.output]), spec(30, 60, 60))
        XCTAssertEqual(range([.overlay]), spec(30, 60, 60))
    }

    func testPartialOutputRunsAtHalfRate() {
        XCTAssertEqual(range([.partialOutput]), spec(15, 30, 30))
    }

    func testBlinkRunsAtTenHertz() {
        XCTAssertEqual(range([.blink]), spec(10, 24, 10))
    }

    func testHighestPriorityDemandWins() {
        XCTAssertEqual(range([.blink, .output]), spec(30, 60, 60))
        XCTAssertEqual(range([.output, .scrollActive, .blink]), spec(80, 120, 120))
        XCTAssertEqual(range([.partialOutput, .blink]), spec(15, 30, 30))
        XCTAssertEqual(range([.output, .scrollDecelerating]), spec(40, 60, 60))
    }

    func testUserSettingCapsMaximumAndPreferred() {
        XCTAssertEqual(range([.scrollActive], .fps60), spec(60, 60, 60))
        XCTAssertEqual(range([.scrollActive], .fps30), spec(30, 30, 30))
        XCTAssertEqual(range([.scrollActive], .fps120), spec(80, 120, 120))
        XCTAssertEqual(range([.output], .fps30), spec(30, 30, 30))
        XCTAssertEqual(range([.output], .fps60), spec(30, 60, 60))
    }

    func testUserSettingNeverRaisesALowDemand() {
        XCTAssertEqual(range([.blink], .fps120), spec(10, 24, 10))
        XCTAssertEqual(range([.partialOutput], .fps120), spec(15, 30, 30))
        XCTAssertEqual(range([.blink], .fps30), spec(10, 24, 10))
    }

    func testCapKeepsMinimumAtMostPreferredAtMostMaximum() {
        for setting in TerminalFrameRateSetting.allCases {
            for demand in FrameDemand.allCases {
                for power in [nominal, lowPower, hot] {
                    guard let r = FrameBudget.range(for: [demand], setting: setting, power: power) else { continue }
                    XCTAssertLessThanOrEqual(r.minimum, r.preferred, "\(demand) \(setting)")
                    XCTAssertLessThanOrEqual(r.preferred, r.maximum, "\(demand) \(setting)")
                    XCTAssertGreaterThan(r.minimum, 0)
                }
            }
        }
    }

    func testLowPowerModeCapsScrollActiveAt60() {
        let r = range([.scrollActive], .auto, lowPower)
        XCTAssertEqual(r?.maximum, 60)
        XCTAssertEqual(r?.preferred, 60)
    }

    func testLowPowerModeCapsOutputAndOverlayAt30() {
        for demand in [FrameDemand.output, .overlay] {
            let r = range([demand], .auto, lowPower)
            XCTAssertEqual(r?.maximum, 30)
            XCTAssertEqual(r?.preferred, 30)
        }
    }

    func testSeriousHeatCapsLikeLowPowerMode() {
        XCTAssertEqual(range([.scrollActive], .auto, hot)?.maximum, 60)
        XCTAssertEqual(range([.output], .auto, hot)?.maximum, 30)
        XCTAssertEqual(range([.scrollActive], .auto, PowerStateSnapshot(thermalState: .critical))?.maximum, 60)
    }

    func testFairHeatDoesNotCap() {
        XCTAssertEqual(range([.scrollActive], .auto, PowerStateSnapshot(thermalState: .fair)), spec(80, 120, 120))
        XCTAssertEqual(range([.output], .auto, PowerStateSnapshot(thermalState: .fair)), spec(30, 60, 60))
    }

    func testLowPowerModeStopsBlinkAndPartialOutput() {
        XCTAssertNil(range([.blink], .auto, lowPower))
        XCTAssertNil(range([.partialOutput], .auto, lowPower))
    }

    func testSeriousHeatAloneKeepsBlinkAndPartialOutput() {
        XCTAssertEqual(range([.blink], .auto, hot), spec(10, 24, 10))
        XCTAssertEqual(range([.partialOutput], .auto, hot), spec(15, 30, 30))
    }

    func testLowPowerModeWithOutputStillRunsOutputWhenBlinkIsAlsoWanted() {
        XCTAssertEqual(range([.blink, .output], .auto, lowPower)?.maximum, 30)
    }

    func testPowerCapAndUserCapCombineToTheLower() {
        XCTAssertEqual(range([.scrollActive], .fps30, lowPower), spec(30, 30, 30))
        XCTAssertEqual(range([.scrollActive], .fps60, lowPower), spec(60, 60, 60))
        XCTAssertEqual(range([.output], .fps60, lowPower), spec(30, 30, 30))
    }

    func testExpensiveNetworkDoesNotChangeFrameRate() {
        let metered = PowerStateSnapshot(isExpensiveNetwork: true, isConstrainedNetwork: true)
        XCTAssertEqual(range([.output], .auto, metered), spec(30, 60, 60))
    }

    func testFrameRateSettingKeepsItsChoicesAfterTheMove() {
        XCTAssertEqual(TerminalFrameRateSetting.allCases.map(\.rawValue), ["auto", "60", "120", "30"])
        XCTAssertNil(TerminalFrameRateSetting.auto.framesPerSecond)
        XCTAssertEqual(TerminalFrameRateSetting.fps120.framesPerSecond, 120)
    }
}
