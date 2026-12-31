#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import SettingsUI

/// Host Monitor UI (#884 PR 2B): Bento cards, 30-pt sparkline, top processes and the poller lifecycle, all UIKit.
@MainActor
final class HostMonitorUIKitTests: XCTestCase {
    private let gib: UInt64 = 1 << 30
    private let mib: UInt64 = 1 << 20

    // MARK: fixtures

    private func process(_ pid: Int, _ name: String, cpu: Double?, rss: UInt64) -> HostMonitorProcess {
        HostMonitorProcess(pid: pid, user: "deploy", command: name, cpuPercent: cpu, residentBytes: rss)
    }

    private func snapshot(cpu: Double? = 38, memoryFraction: Double = 0.68, diskUsed: UInt64 = 342) -> HostMonitorSnapshot {
        let total = 32 * gib
        return HostMonitorSnapshot(
            platform: .linux, hostname: "prod", platformDescription: "Linux 6.8 arm64", cores: 8,
            uptimeSeconds: 14 * 86_400 + 6 * 3_600 + 42 * 60,
            load: HostMonitorLoad(one: 1.42, five: 1.18, fifteen: 0.94), cpuPercent: cpu,
            memory: HostMonitorMemory(
                totalBytes: total, usedBytes: UInt64(Double(total) * memoryFraction),
                swapTotalBytes: 0, swapUsedBytes: 0),
            network: HostMonitorNetwork(interfaceName: "eth0", rxBytesPerSecond: 12_400_000, txBytesPerSecond: 1_800_000),
            disks: [
                HostMonitorDisk(
                    mount: "/", totalBytes: 480 * gib, usedBytes: diskUsed * gib, availableBytes: (480 - diskUsed) * gib),
                HostMonitorDisk(
                    mount: "/Volumes/data", totalBytes: 2_000 * gib, usedBytes: 600 * gib, availableBytes: 1_400 * gib),
            ],
            processes: [
                process(101, "vitest", cpu: 64.5, rss: 612 * mib),
                process(102, "claude", cpu: 142.0, rss: UInt64(1.8 * Double(gib))),
                process(103, "postgres", cpu: 3.2, rss: 6 * gib),
                process(104, "sshd", cpu: 0.1, rss: 12 * mib),
            ])
    }

    private let target = ServerInfoTarget(id: "prod", name: "Production", address: "example@example.invalid")

    private final class Collector: HostMonitorCollecting {
        var calls = 0
        func collectSample(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HostMonitorRawSample {
            calls += 1
            return HostMonitorRawSample(
                platform: .linux, hostname: "prod", platformDescription: "Linux", cores: 8, receivedAt: 0)
        }
    }

    /// Never fires on its own, so the poller makes exactly one probe until stopped.
    private struct IdleClock: HostMonitorClock {
        func sleep(seconds: Double) async throws { try await Task.sleep(nanoseconds: 3_600 * 1_000_000_000) }
    }

    private func makeController(
        theme: ShinTheme = .appDark, collector: Collector = Collector(), copy: @escaping (String) -> Void = { _ in }
    ) -> HostMonitorViewController {
        let poller = HostMonitorPoller(target: target, collector: collector, clock: IdleClock())
        return HostMonitorViewController(theme: theme, poller: poller, liveModel: nil, copyText: copy)
    }

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func view(_ identifier: String, in vc: UIViewController) throws -> UIView {
        try XCTUnwrap(descendants(of: vc.view).first { $0.accessibilityIdentifier == identifier }, "no \(identifier)")
    }

    private func host(_ vc: UIViewController, size: CGSize = CGSize(width: 393, height: 1400), theme: HostRender.Theme = .dark) {
        HostRender.host(vc, size: size, theme: theme)
        vc.view.layoutIfNeeded()
    }

    // MARK: 1. cards, thresholds, sort, copy, open top

    func testBentoCardsSparklineSemanticThresholdsAndProcessSortSwitch() throws {
        var copied: [String] = []
        let vc = makeController(copy: { copied.append($0) })
        host(vc)
        let theme = ShinTheme.appDark
        let cards = vc.cardsView

        // < 75%: monochrome ink, no alarm word.
        for cpu in [20.0, 30.0, 38.0] { vc.apply(snapshot: snapshot(cpu: cpu)) }
        XCTAssertEqual(cards.cpuCard.valueLabel.text, "38%")
        XCTAssertEqual(try XCTUnwrap(cards.cpuCard.sparkline).lineLayer.strokeColor, theme.text.uiColor.cgColor)
        XCTAssertTrue(cards.cpuCard.statusLabel.isHidden)
        XCTAssertEqual(try XCTUnwrap(cards.memoryCard.bar).fillColor, theme.text.uiColor)
        XCTAssertEqual(try XCTUnwrap(cards.cpuCard.sparkline).samples, [20, 30, 38])
        XCTAssertEqual(try XCTUnwrap(cards.cpuCard.sparkline).intrinsicContentSize.height, 30)

        // 80%: warning ink + the word "High".
        vc.apply(snapshot: snapshot(cpu: 80, memoryFraction: 0.80))
        XCTAssertEqual(try XCTUnwrap(cards.cpuCard.sparkline).lineLayer.strokeColor, theme.warning.uiColor.cgColor)
        XCTAssertEqual(cards.cpuCard.statusLabel.text, "High")
        XCTAssertFalse(cards.cpuCard.statusLabel.isHidden)
        XCTAssertEqual(cards.memoryCard.statusLabel.text, "High")
        XCTAssertEqual(try XCTUnwrap(cards.memoryCard.bar).fillColor, theme.warning.uiColor)

        // 95%: danger ink + "Critical"; the disk at 95% reads "Full".
        vc.apply(snapshot: snapshot(cpu: 95, memoryFraction: 0.95, diskUsed: 456))
        XCTAssertEqual(try XCTUnwrap(cards.cpuCard.sparkline).lineLayer.strokeColor, theme.danger.uiColor.cgColor)
        XCTAssertEqual(cards.cpuCard.statusLabel.text, "Critical")
        XCTAssertEqual(cards.memoryCard.statusLabel.text, "Critical")
        XCTAssertEqual(cards.diskCard.statusLabel.text, "Full")
        XCTAssertEqual(try XCTUnwrap(cards.diskCard.bar).fillColor, theme.danger.uiColor)
        // Disk thresholds are 85 / 95: 87% is High, not Critical.
        vc.apply(snapshot: snapshot(diskUsed: 417))
        XCTAssertEqual(cards.diskCard.statusLabel.text, "High")

        // First Linux delta still pending: an ellipsis, not "0%".
        vc.apply(snapshot: snapshot(cpu: nil))
        XCTAssertEqual(cards.cpuCard.valueLabel.text, "…")

        // Top processes: CPU order, then Memory order via the native segmented control.
        vc.apply(snapshot: snapshot())
        let segment = try XCTUnwrap(try view("hostMonitor.processSort", in: vc) as? UISegmentedControl)
        XCTAssertEqual(segment.numberOfSegments, 2)
        XCTAssertEqual([segment.titleForSegment(at: 0), segment.titleForSegment(at: 1)], ["CPU", "Memory"])
        XCTAssertEqual(vc.processCommandTexts, ["claude", "vitest", "postgres", "sshd"])
        segment.selectedSegmentIndex = 1
        segment.sendActions(for: .valueChanged)
        host(vc)
        XCTAssertEqual(vc.processCommandTexts, ["postgres", "claude", "vitest", "sshd"])

        // Tap-to-copy the address and the Terminal hand-off.
        let identity = try XCTUnwrap(try view("hostMonitor.identity", in: vc) as? UIControl)
        identity.sendActions(for: .touchUpInside)
        XCTAssertEqual(copied, ["example@example.invalid"])
        var opened = 0
        vc.onOpenTopInTerminal = { opened += 1 }
        let open = try XCTUnwrap(try view("hostMonitor.openTop", in: vc) as? UIControl)
        open.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened, 1)
        var details = 0, hook = 0
        vc.onConnectionDetails = { details += 1 }
        vc.onHookSetup = { hook += 1 }
        try XCTUnwrap(try view("hostMonitor.connectionDetails", in: vc) as? UIControl).sendActions(for: .touchUpInside)
        try XCTUnwrap(try view("hostMonitor.hookSetup", in: vc) as? UIControl).sendActions(for: .touchUpInside)
        XCTAssertEqual([details, hook], [1, 1])
    }

    // MARK: 2. accessibility

    func testAccessibilityAuditPassesLightDarkLargeAndAX3WithSingleColumnReflow() throws {
        let sizes: [(String, CGSize)] = [
            ("iphone", CGSize(width: 393, height: 852)),
            ("ipad-popover", CGSize(width: 420, height: 600)),
            ("ipad-formsheet", CGSize(width: 520, height: 680)),
        ]
        var runs = 0
        for (themeName, theme, style) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                          ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for category in [UIContentSizeCategory.large, .accessibilityExtraLarge] {
                for (device, size) in sizes {
                    let vc = makeController(theme: theme)
                    // Host first: fonts are built against the emulated Dynamic Type of the hosted traits.
                    HostRender.host(vc, size: size, theme: style, contentSizeCategory: category)
                    vc.apply(snapshot: snapshot())
                    let report = AccessibilityAudit.run(
                        vc, screen: "host-monitor-\(device)-\(themeName)", size: size, theme: style, category: category)
                    XCTAssertTrue(report.isClean, report.detail())
                    runs += 1
                    let cards = vc.cardsView
                    let sameColumn = abs(cards.cpuCard.frame.minX - cards.memoryCard.frame.minX) < 1
                    if category == .accessibilityExtraLarge {
                        XCTAssertTrue(sameColumn, "AX3 must reflow to one column (\(device) \(themeName))")
                        XCTAssertEqual(cards.columnCount, 1)
                    } else {
                        XCTAssertFalse(sameColumn, "Large keeps two columns (\(device) \(themeName))")
                        XCTAssertEqual(cards.columnCount, 2)
                    }
                    for control in descendants(of: vc.view).compactMap({ $0 as? UIControl }) where !control.isHidden {
                        let frame = control.convert(control.bounds, to: vc.view)
                        XCTAssertGreaterThanOrEqual(
                            frame.height, 44, "\(control.accessibilityIdentifier ?? "\(type(of: control))") too short")
                    }
                }
            }
        }
        XCTAssertEqual(runs, 12)
    }

    // MARK: 3. lifecycle

    func testViewDisappearImmediatelyCancelsLivePoller() throws {
        let collector = Collector()
        let vc = makeController(collector: collector)
        host(vc)
        vc.beginAppearanceTransition(true, animated: false)
        vc.endAppearanceTransition()
        XCTAssertTrue(vc.poller.isRunning)

        vc.beginAppearanceTransition(false, animated: false)
        XCTAssertFalse(vc.poller.isRunning, "stopped synchronously, before the transition even ends")
        vc.endAppearanceTransition()
        XCTAssertEqual(vc.poller.state, .stopped)
        let callsAtHide = collector.calls
        let expectation = expectation(description: "settle")
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 100_000_000)
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2)
        XCTAssertEqual(collector.calls, callsAtHide, "0 collector calls after the view disappears")
    }

    // MARK: Tier A renders

    func testTierARendersAcrossDevicesAndThemes() throws {
        let scenes: [(String, CGSize, UIContentSizeCategory)] = [
            ("iphone-medium", CGSize(width: 393, height: 470), .large),
            ("iphone-large", CGSize(width: 393, height: 780), .large),
            ("ipad-popover-420x600", CGSize(width: 420, height: 600), .large),
            ("ipad-formsheet-520x680", CGSize(width: 520, height: 680), .large),
            ("iphone-ax3", CGSize(width: 393, height: 2600), .accessibilityExtraLarge),
        ]
        var written = 0
        for (themeName, theme, style) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                          ("light", ShinTheme.appLight, HostRender.Theme.light)] {
            for (scene, size, category) in scenes {
                let vc = makeController(theme: theme)
                let nav = UINavigationController(rootViewController: vc)
                HostRender.host(nav, size: size, theme: style, contentSizeCategory: category)
                for cpu in [12.0, 20, 33, 28, 41, 52, 47, 38, 44, 61, 72, 80, 64, 58] { vc.apply(snapshot: snapshot(cpu: cpu)) }
                let png = try HostRender.png(of: nav, size: size, theme: style, contentSizeCategory: category)
                XCTAssertGreaterThan(png.count, 1000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(png, name: "host-monitor-\(scene)-\(themeName)", to: directory)
                    written += 1
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 10) }
    }
}
#endif
