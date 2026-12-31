import Foundation
import ScreenUI
import ShinphonyRemoteScreen
import XCTest

final class ScreenQualityTests: XCTestCase {
    func testAutoOnUnconstrainedWiFiUses6Mbps60FpsAndDeviceSide() {
        let limits = ScreenQualityLimits.resolve(
            preset: .auto,
            resolution: .auto,
            network: .unconstrained,
            maxScreenSidePixels: 1704
        )
        XCTAssertEqual(
            limits,
            ScreenQualityLimits(
                effectivePreset: .auto,
                maxBitsPerSecond: 6_000_000,
                maxFps: 60,
                maxWidth: 1704,
                maxHeight: 1704
            )
        )
    }

    func testAutoOnCellularOrLowDataModeSwitchesToDataSaver() {
        let cellular = ScreenNetworkPath(isExpensive: true, isConstrained: false, isSatisfied: true)
        XCTAssertTrue(cellular.usesDataSaverInAuto)
        XCTAssertEqual(
            ScreenQualityLimits.resolve(
                preset: .auto,
                resolution: .auto,
                network: cellular,
                maxScreenSidePixels: 1704
            ),
            ScreenQualityLimits(
                effectivePreset: .dataSaver,
                maxBitsPerSecond: 1_000_000,
                maxFps: 15,
                maxWidth: 1280,
                maxHeight: 1280
            )
        )

        let lowData = ScreenNetworkPath(isExpensive: false, isConstrained: true, isSatisfied: true)
        XCTAssertTrue(lowData.usesDataSaverInAuto)
        XCTAssertEqual(
            ScreenQualityLimits.resolve(
                preset: .auto,
                resolution: .auto,
                network: lowData,
                maxScreenSidePixels: 844
            ),
            ScreenQualityLimits(
                effectivePreset: .dataSaver,
                maxBitsPerSecond: 1_000_000,
                maxFps: 15,
                maxWidth: 844,
                maxHeight: 844
            )
        )
    }

    func testBestQualityIgnoresConstrainedNetworkAndMbpsCapAppliesAsCeiling() {
        let constrained = ScreenNetworkPath(isExpensive: true, isConstrained: true, isSatisfied: true)
        let best = ScreenQualityLimits.resolve(
            preset: .best,
            resolution: .p1080,
            network: constrained,
            maxScreenSidePixels: 844
        )
        XCTAssertEqual(best.effectivePreset, .best)
        XCTAssertEqual(best.maxBitsPerSecond, 12_000_000)
        XCTAssertEqual(best.maxFps, 60)
        XCTAssertEqual(best.maxWidth, 1920)
        XCTAssertEqual(best.maxHeight, 1920)

        let capped = ScreenQualityLimits.resolve(
            preset: .best,
            resolution: .p720,
            network: .unconstrained,
            maxScreenSidePixels: 844,
            maxMbps: 3
        )
        XCTAssertEqual(capped.maxBitsPerSecond, 3_000_000)
        XCTAssertEqual(capped.maxWidth, 1280)

        let nativeAuto = ScreenQualityLimits.resolve(
            preset: .auto,
            resolution: .native,
            network: .unconstrained,
            maxScreenSidePixels: 844
        )
        XCTAssertEqual(nativeAuto.maxWidth, 0)
        XCTAssertEqual(nativeAuto.maxHeight, 0)

        let nativeDataSaver = ScreenQualityLimits.resolve(
            preset: .dataSaver,
            resolution: .native,
            network: .unconstrained,
            maxScreenSidePixels: 844
        )
        XCTAssertEqual(nativeDataSaver.maxWidth, 1280)
        XCTAssertEqual(nativeDataSaver.maxHeight, 1280)
    }

    func testNWPathScreenNetworkMonitorStartsAndStopsCleanly() {
        let monitor = NWPathScreenNetworkMonitor()
        XCTAssertFalse(monitor.isRunning)
        let received = LockedFlag()
        monitor.start { _ in
            received.set()
        }
        XCTAssertTrue(monitor.isRunning)
        monitor.stop()
        XCTAssertFalse(monitor.isRunning)
    }

    @MainActor
    func testNetworkPathTransitionsPushAutoQualityLimitsOverWire() async throws {
        let transport = FakeByteTransport()
        let network = ManualScreenNetworkMonitor(initialPath: .unconstrained)
        let controller = ScreenSessionController(
            serverName: "Studio Mac",
            maxScreenSidePixels: 1704,
            networkMonitor: network,
            dialer: {
                ScreenDialEndpoint(transport: transport, token: "tok-123")
            }
        )
        controller.connect()
        try await waitUntilMain { transport.outboundMessages.count >= 1 }
        transport.pushFromHost(.welcome(version: 1, width: 1440, height: 900, codec: .hevc))
        try await waitUntilMain { controller.state == .connected }

        XCTAssertEqual(controller.appliedQualityLimits?.effectivePreset, .auto)
        XCTAssertEqual(controller.appliedQualityLimits?.maxBitsPerSecond, 6_000_000)

        network.update(ScreenNetworkPath(isExpensive: true, isConstrained: false, isSatisfied: true))
        try await waitUntilMain { controller.appliedQualityLimits?.effectivePreset == .dataSaver }

        XCTAssertTrue(
            transport.outboundMessages.contains(
                .settings(preset: 2, maxBitsPerSecond: 1_000_000, maxFps: 15, maxWidth: 1280, maxHeight: 1280)
            )
        )

        network.update(.unconstrained)
        try await waitUntilMain { controller.appliedQualityLimits?.effectivePreset == .auto }
        XCTAssertTrue(
            transport.outboundMessages.contains(
                .settings(preset: 0, maxBitsPerSecond: 6_000_000, maxFps: 60, maxWidth: 1704, maxHeight: 1704)
            )
        )
        controller.close()
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    func set() { lock.withLock { flag = true } }
    var isSet: Bool { lock.withLock { flag } }
}
