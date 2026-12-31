import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinTrace
import UIKit
import XCTest
@testable import SettingsUI

private struct UIKitLiveFailure: Error {}

@MainActor
final class UIKitLiveBridge: LiveTaskActivityBridging {
    var value: LiveTaskActivityState
    var starts = 0
    var stops = 0
    var bindFails = false
    var stopFails = false

    init(_ value: LiveTaskActivityState = LiveTaskActivityState()) {
        self.value = value
    }

    func status() async throws -> LiveTaskActivityState { value }

    func start(hostId: String, hostName: String) async throws -> String {
        starts += 1
        value.activityId = "id"
        value.hostId = hostId
        value.hostName = hostName
        value.phase = "starting"
        return "id"
    }

    func bind(activityId: String, ticket: String, prefix: String) async throws {
        if bindFails { throw UIKitLiveFailure() }
        value.activityId = activityId
        value.phase = "ready"
    }

    func stop(activityId: String) async throws {
        stops += 1
        if stopFails { throw UIKitLiveFailure() }
        value.activityId = nil
        value.hostId = nil
        value.hostName = nil
        value.phase = "off"
    }

    func openSettings() async throws {}
}

@MainActor
final class UIKitLiveRelay: LiveTaskRelaying {
    var pathPrefix = "/invite/test"
    private(set) var calls: [String] = []
    private(set) var autoRequests: [LiveActivityAutoRequest] = []
    var beginFails = false

    func beginLiveActivity(hostId: String, activityId: String) async throws -> String {
        calls.append("POST /v1/live-activity")
        if beginFails { throw UIKitLiveFailure() }
        return "ticket"
    }

    func endLiveActivity(_ activityId: String) async throws {
        calls.append("DELETE /v1/live-activity")
    }

    func setAutoLiveActivity(_ request: LiveActivityAutoRequest) async throws {
        calls.append("PUT /v1/live-activity/auto")
        autoRequests.append(request)
    }
}

@MainActor
final class UIKitStatusGate: BiometricStatusGate {
    var hardwareWindowOpen = false
    var biometricEnabled = false
    var windowOpen = false
    func hardwareUnlockWindowOpen() async -> Bool { hardwareWindowOpen }
    func biometricEnabled() async -> Bool { biometricEnabled }
    func biometricWindowOpen() async -> Bool { windowOpen }
}

@MainActor
final class UIKitStatusCollector: ServerStatusCollecting {
    var calls = 0
    private(set) var allowAuthorization: [Bool] = []
    var hold = false
    private var release: CheckedContinuation<Void, Never>?
    var next: () throws -> HardwareStatusSnapshot = {
        throw ServerStatusError.other
    }

    func collectStatus(for target: ServerInfoTarget, allowAuthorization: Bool) async throws -> HardwareStatusSnapshot {
        calls += 1
        self.allowAuthorization.append(allowAuthorization)
        if hold {
            await withCheckedContinuation { continuation in release = continuation }
        }
        return try next()
    }

    func releaseHeldCall() {
        hold = false
        release?.resume()
        release = nil
    }
}

@MainActor
final class SupportUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let tall = CGSize(width: 393, height: 1600)

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func labels(in root: UIView) -> [UILabel] {
        descendants(of: root).compactMap { $0 as? UILabel }
    }

    private func texts(in root: UIView) -> [String] {
        labels(in: root).compactMap(\.text).filter { !$0.isEmpty }
    }

    private func cell(_ identifier: String, in vc: UIViewController) -> UITableViewCell? {
        vc.view.layoutIfNeeded()
        return descendants(of: vc.view).compactMap { $0 as? UITableViewCell }
            .first { $0.accessibilityIdentifier == identifier }
    }

    private func rowTexts(_ identifier: String, in vc: UIViewController) -> [String] {
        cell(identifier, in: vc).map(texts(in:)) ?? []
    }

    private func tap(_ identifier: String, in vc: SettingsListViewController,
                     file: StaticString = #filePath, line: UInt = #line) throws {
        let cell = try XCTUnwrap(cell(identifier, in: vc), "no row \(identifier)", file: file, line: line)
        let index = try XCTUnwrap(vc.tableView.indexPath(for: cell), file: file, line: line)
        vc.tableView.delegate?.tableView?(vc.tableView, didSelectRowAt: index)
        vc.tableView.layoutIfNeeded()
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<1000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("condition never met")
    }

    private func assertNothingTruncated(_ vc: UIViewController, width: CGFloat,
                                        file: StaticString = #filePath, line: UInt = #line) {
        var checked = 0
        for label in labels(in: vc.view) where !(label.text ?? "").isEmpty && !label.isHidden {
            checked += 1
            let fitted = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude))
            XCTAssertGreaterThanOrEqual(
                label.bounds.height + 1, fitted.height, "truncated label: \(label.text ?? "")", file: file, line: line)
            XCTAssertLessThanOrEqual(
                label.convert(label.bounds, to: vc.view).maxX, width + 0.5, "off screen: \(label.text ?? "")",
                file: file, line: line)
        }
        XCTAssertGreaterThan(checked, 3, file: file, line: line)
    }

    private func sampleSnapshot() -> HardwareStatusSnapshot {
        HardwareStatusSnapshot(
            hostname: "Mac mini",
            osInfo: "Darwin 25.0",
            uptime: "up 2 days, 3:00",
            workingDirectory: "/Users/tester/project",
            loadAverage: "0.42 0.38 0.30",
            memoryUsage: "4.2 / 8.0 GB",
            diskUsage: "38 / 120 GB (32%)",
            checkedAt: now)
    }

    private func diagnosticsFixture() -> SupportDiagnostics {
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "debug")
        diagnostics.record(.ssh, .connected)
        diagnostics.record(.localStorage, .failed)
        diagnostics.recordSsh(1, stage: .authenticated, role: .target)
        diagnostics.recordPairing(.unverifiedRelease)
        diagnostics.recordHook(.noRegistry)
        diagnostics.recordLiveActivity(.restored)
        return diagnostics
    }

    private func traceFixture() -> TapTrace {
        let now = self.now
        let trace = TapTrace(clock: { now })
        trace.record(
            .tapNotification,
            event: "private-host.local",
            data: [
                "host": .string("private-host.local"),
                "user": .string("alice"),
                "path": .string("/Users/alice/secret.txt"),
                "terminal": .string("cat ~/.ssh/id_rsa"),
            ])
        return trace
    }

    func testSummaryWindowCopyExportAndPrivacy() async throws {
        let trace = traceFixture()
        let diagnostics = diagnosticsFixture()
        var clipboard: [String] = []
        var exports: [(text: String, name: String)] = []
        var sheets: [UIActivityViewController] = []
        let vc = SupportDiagnosticsViewController(
            theme: .shinphonyDark,
            diagnostics: diagnostics,
            trace: trace,
            now: { self.now },
            copyText: { clipboard.append($0) },
            exportTrace: { text, name in
                exports.append((text, name))
                return URL(fileURLWithPath: "/tmp/\(name)")
            },
            presentShareSheet: { sheets.append($0) })
        HostRender.host(vc, size: tall, theme: .dark)

        let summaryView = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UITextView }
            .first { $0.accessibilityIdentifier == "support.summary" })
        let summary = try XCTUnwrap(summaryView.text)
        XCTAssertTrue(summary.contains("shinphony-support-v1"))
        for secret in ["private-host.local", "alice", "/Users/alice", "id_rsa"] {
            XCTAssertFalse(summary.contains(secret), "summary leaked \(secret)")
        }
        XCTAssertEqual(rowTexts("support.traceCount", in: vc), ["1 tap · 1 step"])

        try tap("support.copySummary", in: vc)
        let copiedSummary = try XCTUnwrap(clipboard.last)
        XCTAssertTrue(copiedSummary.contains("shinphony-support-v1"))
        for secret in ["private-host.local", "alice", "/Users/alice", "id_rsa"] {
            XCTAssertFalse(copiedSummary.contains(secret))
        }

        vc.selectWindow(.day)
        XCTAssertEqual(vc.selectedWindow, .day)
        let windows = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UISegmentedControl }.first)
        XCTAssertEqual(windows.selectedSegmentIndex, 1)

        try tap("support.copyTrace", in: vc)
        let copiedTrace = try XCTUnwrap(clipboard.last)
        XCTAssertTrue(copiedTrace.contains("\"v\""))
        XCTAssertTrue(copiedTrace.contains("\"app\""))

        try tap("support.exportTrace", in: vc)
        await waitUntil { exports.count == 1 }
        await waitUntil { sheets.count == 1 }
        let exported = try XCTUnwrap(exports.first)
        XCTAssertTrue(exported.name.hasPrefix("tap-trace-"))
        XCTAssertTrue(exported.name.hasSuffix(".json"))
        XCTAssertTrue(exported.text.contains("\"app\""))
        XCTAssertEqual(vc.lastShareItems.count, 1)
        XCTAssertEqual(
            (vc.lastShareItems.first as? URL)?.lastPathComponent, exported.name)
        XCTAssertFalse(vc.view.hasAmbiguousLayout)

        let failedVC = SupportDiagnosticsViewController(
            theme: .shinphonyDark,
            diagnostics: diagnostics,
            trace: trace,
            now: { self.now },
            copyText: { _ in },
            exportTrace: { _, _ in throw UIKitLiveFailure() })
        HostRender.host(failedVC, size: tall, theme: .dark)
        try tap("support.exportTrace", in: failedVC)
        await waitUntil { failedVC.status?.isError == true }
        // The failure shows under the row that failed.
        XCTAssertTrue(rowTexts("support.exportTrace", in: failedVC).contains("Could not save the trace. Copy it instead."))
    }

    func testExportPresentsShareSheetWithTraceFileAndRemovesIt() async throws {
        let trace = traceFixture()
        let name = tapTraceFileName(at: now) + ".json"
        let expectedURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("shinphony-support", isDirectory: true)
            .appendingPathComponent(name)
        try? FileManager.default.removeItem(at: expectedURL)

        var sheets: [UIActivityViewController] = []
        let vc = SupportDiagnosticsViewController(
            theme: .shinphonyDark,
            diagnostics: diagnosticsFixture(),
            trace: trace,
            now: { self.now },
            copyText: { _ in },
            presentShareSheet: { sheets.append($0) })
        HostRender.host(vc, size: HostRender.Device.iPad.size, theme: .dark)

        try tap("support.exportTrace", in: vc)
        await waitUntil { sheets.count == 1 }

        let sheet = try XCTUnwrap(sheets.first)
        XCTAssertEqual(vc.lastShareItems.count, 1)
        let url = try XCTUnwrap(vc.lastShareItems.first as? URL)
        XCTAssertEqual(url, expectedURL)
        XCTAssertEqual(url.pathExtension, "json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("\"app\""))
        XCTAssertTrue(text.contains("\"v\""))

        // The iPad share sheet points at the Export row.
        let popover = try XCTUnwrap(sheet.popoverPresentationController)
        XCTAssertEqual(popover.sourceView?.accessibilityIdentifier, "support.exportTrace")
        XCTAssertNil(vc.status)

        sheet.completionWithItemsHandler?(nil, true, nil, nil)
        await waitUntil { !FileManager.default.fileExists(atPath: url.path) }
        await waitUntil { vc.status?.text == "Shared" }
        XCTAssertTrue(rowTexts("support.exportTrace", in: vc).contains("Shared"))
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
    }

    func testCancellingShareSheetRemovesTheFileAndShowsNoStatus() async throws {
        let trace = traceFixture()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("shinphony-support", isDirectory: true)
            .appendingPathComponent(tapTraceFileName(at: now) + ".json")
        try? FileManager.default.removeItem(at: url)

        var sheets: [UIActivityViewController] = []
        let vc = SupportDiagnosticsViewController(
            theme: .shinphonyDark,
            diagnostics: diagnosticsFixture(),
            trace: trace,
            now: { self.now },
            copyText: { _ in },
            presentShareSheet: { sheets.append($0) })
        HostRender.host(vc, size: tall, theme: .dark)
        try tap("support.exportTrace", in: vc)
        await waitUntil { sheets.count == 1 }
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        try XCTUnwrap(sheets.first).completionWithItemsHandler?(nil, false, nil, nil)
        await waitUntil { !FileManager.default.fileExists(atPath: url.path) }
        await waitUntil { vc.status == nil }
        XCTAssertEqual(rowTexts("support.exportTrace", in: vc), ["Export tap trace"])
    }

    func testCloseCallsBackAndPopsAPushedPage() throws {
        var closed = 0
        let vc = SupportDiagnosticsViewController(
            theme: .shinphonyDark,
            diagnostics: diagnosticsFixture(),
            trace: traceFixture(),
            now: { self.now },
            copyText: { _ in },
            onClose: { closed += 1 })
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.close()
        XCTAssertEqual(closed, 1)
        XCTAssertFalse(nav.topViewController === vc)
        XCTAssertEqual(nav.viewControllers.count, 1)
    }

    func testPageFitsNarrowWidthAtAccessibilityExtraLargeWithFortyFourPointRows() throws {
        let vc = SupportDiagnosticsViewController(
            theme: .shinphonyDark,
            diagnostics: diagnosticsFixture(),
            trace: traceFixture(),
            now: { self.now },
            copyText: { _ in })
        HostRender.host(
            vc, size: CGSize(width: 320, height: 3000), theme: .dark,
            contentSizeCategory: .accessibilityExtraLarge)
        vc.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        for id in ["support.copySummary", "support.clear", "support.windowCell", "support.copyTrace", "support.exportTrace"] {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(cell(id, in: vc), id).bounds.height, ShinHitSize.touch, id)
        }
        assertNothingTruncated(vc, width: 320)
    }

    func testSupportDiagnosticsDeallocates() async {
        weak var weakVC: SupportDiagnosticsViewController?
        do {
            let vc = SupportDiagnosticsViewController(
                theme: .shinphonyDark,
                diagnostics: diagnosticsFixture(),
                trace: traceFixture(),
                now: { self.now },
                copyText: { _ in })
            weakVC = vc
            HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertNotNil(weakVC)
        }
        for _ in 0..<200 where weakVC != nil { await Task.yield() }
        XCTAssertNil(weakVC)
    }

    func testServerInfoLoadingMetricsErrorAndPullToRefresh() async throws {
        let collector = UIKitStatusCollector()
        collector.hold = true
        collector.next = { [snapshot = sampleSnapshot()] in snapshot }
        let target = ServerInfoTarget(
            id: "host", name: "Mac mini", address: "mini.local", keyKind: .none)
        let model = ServerInfoModel(
            target: target, collector: collector, gate: UIKitStatusGate())
        let vc = ServerInfoViewController(theme: .shinphonyDark, model: model)
        HostRender.host(vc, size: tall, theme: .dark)

        let refresh = try XCTUnwrap(vc.scrollView.refreshControl)
        XCTAssertEqual(refresh.accessibilityIdentifier, "serverInfo.refresh")
        XCTAssertEqual(vc.title, "Server info")
        let refreshTask = Task { await vc.refresh(silent: false) }
        await waitUntil { collector.calls == 1 && model.status.kind == .checking }
        vc.view.setNeedsLayout()
        vc.view.layoutIfNeeded()
        let loading = try XCTUnwrap(cell("serverInfo.loading", in: vc))
        let spinner = try XCTUnwrap(descendants(of: loading).compactMap { $0 as? UIActivityIndicatorView }.first)
        XCTAssertTrue(spinner.isAnimating)
        XCTAssertTrue(rowTexts("serverInfo.statusCell", in: vc).contains("Checking…"))
        XCTAssertEqual(texts(in: loading), ["Refreshing host status…"])

        collector.releaseHeldCall()
        await refreshTask.value
        vc.view.layoutIfNeeded()
        XCTAssertEqual(rowTexts("serverInfo.statusCell", in: vc), ["Mac mini", "Online"])
        XCTAssertEqual(rowTexts("serverInfo.metric.host", in: vc), ["Host", "Mac mini"])
        XCTAssertEqual(rowTexts("serverInfo.metric.os", in: vc), ["OS / platform", "Darwin 25.0"])
        XCTAssertEqual(rowTexts("serverInfo.metric.cpu", in: vc), ["CPU load", "0.42 0.38 0.30"])
        XCTAssertEqual(rowTexts("serverInfo.metric.memory", in: vc), ["Memory", "4.2 / 8.0 GB"])
        XCTAssertEqual(rowTexts("serverInfo.metric.disk", in: vc), ["Disk", "38 / 120 GB (32%)"])
        XCTAssertEqual(rowTexts("serverInfo.metric.uptime", in: vc), ["Uptime", "up 2 days, 3:00"])
        XCTAssertEqual(collector.allowAuthorization, [true])

        collector.next = { throw ServerStatusError.timeout }
        refresh.sendActions(for: .valueChanged)
        await waitUntil { collector.calls == 2 && model.status.kind == .failed }
        await waitUntil { !refresh.isRefreshing }
        vc.view.layoutIfNeeded()
        XCTAssertEqual(rowTexts("serverInfo.error", in: vc), ["Connection timed out."])
        try tap("serverInfo.retry", in: vc)
        await waitUntil { collector.calls == 3 }
    }

    func testServerInfoLiveActivitySwitchAndOtherHostRow() async throws {
        let bridge = UIKitLiveBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id",
                hostId: "host", hostName: "Mac mini", phase: "ready",
                pushToStart: true, startToken: String(repeating: "c", count: 64)))
        let relay = UIKitLiveRelay()
        let store = MemoryLiveTaskStatusStore()
        let live = LiveTaskStatusModel(
            hostId: "host", hostName: "Mac mini", canStart: true,
            bridge: bridge, relay: relay, store: store)
        await store.setAuto(hostId: "host", on: true)
        await store.setSentStartToken(String(repeating: "c", count: 64))
        await live.refresh()
        let serverModel = ServerInfoModel(
            target: ServerInfoTarget(
                id: "host", name: "Mac mini", address: "mini.local", keyKind: .none),
            collector: UIKitStatusCollector(), gate: UIKitStatusGate(),
            initialStatus: .online(sampleSnapshot()))
        let vc = ServerInfoViewController(
            theme: .shinphonyDark, model: serverModel, liveModel: live)
        HostRender.host(vc, size: tall, theme: .dark)

        XCTAssertEqual(rowTexts("serverInfo.live.message", in: vc).first, "Following Mac mini")
        let autoCell = try XCTUnwrap(cell("serverInfo.live.autoCell", in: vc))
        XCTAssertTrue(texts(in: autoCell).contains("Show automatically"))
        XCTAssertGreaterThanOrEqual(autoCell.bounds.height, ShinHitSize.touch)
        let toggleSwitch = try XCTUnwrap(descendants(of: autoCell).compactMap { $0 as? ShinSwitch }.first)
        XCTAssertEqual(toggleSwitch.accessibilityIdentifier, "serverInfo.live.auto")
        XCTAssertEqual(toggleSwitch.switchControl.accessibilityLabel, "Show automatically")
        toggleSwitch.tapForTesting()
        await waitUntil { relay.autoRequests.count == 1 }
        XCTAssertEqual(relay.autoRequests.last?.enabled, false)
        vc.view.layoutIfNeeded()
        let toggle = try XCTUnwrap(cell("serverInfo.live.toggle", in: vc))
        XCTAssertEqual(texts(in: toggle), ["Stop"])
        XCTAssertGreaterThanOrEqual(toggle.bounds.height, ShinHitSize.touch)

        let otherBridge = UIKitLiveBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id",
                hostId: "other-host", hostName: "Mac mini", phase: "ready"))
        let otherRelay = UIKitLiveRelay()
        let otherModel = LiveTaskStatusModel(
            hostId: "host", hostName: "Home Lab", canStart: true,
            bridge: otherBridge, relay: otherRelay,
            store: MemoryLiveTaskStatusStore())
        await otherModel.refresh()
        let otherVC = ServerInfoViewController(
            theme: .shinphonyDark, model: serverModel, liveModel: otherModel)
        HostRender.host(otherVC, size: tall, theme: .dark)
        XCTAssertEqual(rowTexts("serverInfo.live.other", in: otherVC), ["Live Activity", "following Mac mini"])
        XCTAssertFalse(texts(in: otherVC.view).contains { $0.contains("Already following") })
        let switchRow = try XCTUnwrap(cell("serverInfo.live.switch", in: otherVC))
        XCTAssertEqual(texts(in: switchRow), ["Switch"])
        XCTAssertGreaterThanOrEqual(switchRow.bounds.height, ShinHitSize.touch)
        try tap("serverInfo.live.switch", in: otherVC)
        await waitUntil { otherModel.titleText == "Following Home Lab" }
        XCTAssertEqual(otherBridge.stops, 1)
        XCTAssertEqual(otherBridge.starts, 1)
    }

    func testServerInfoCloseAndDeallocWithActivePollAndRefresh() async throws {
        var closed = 0
        let collector = UIKitStatusCollector()
        collector.hold = true
        collector.next = { [snapshot = sampleSnapshot()] in snapshot }
        let bridge = UIKitLiveBridge(
            LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id",
                hostId: "host", hostName: "Mac mini", phase: "starting"))
        let live = LiveTaskStatusModel(
            hostId: "host", hostName: "Mac mini", canStart: true,
            bridge: bridge, relay: UIKitLiveRelay(),
            store: MemoryLiveTaskStatusStore())
        await live.refresh()
        XCTAssertTrue(live.needsStartingPoll)

        weak var weakVC: ServerInfoViewController?
        do {
            let model = ServerInfoModel(
                target: ServerInfoTarget(
                    id: "host", name: "Mac mini", address: "mini.local", keyKind: .none),
                collector: collector, gate: UIKitStatusGate())
            let vc = ServerInfoViewController(
                theme: .shinphonyDark, model: model, liveModel: live,
                onClose: { closed += 1 })
            weakVC = vc
            let nav = UINavigationController(rootViewController: UIViewController())
            nav.pushViewController(vc, animated: false)
            HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
            XCTAssertNil(vc.navigationItem.rightBarButtonItem, "pushed: the system Back button closes")
            vc.close()
            XCTAssertEqual(closed, 1)
            XCTAssertFalse(nav.topViewController === vc)

            let vc2 = ServerInfoViewController(theme: .shinphonyDark, model: model)
            HostRender.host(vc2, size: HostRender.Device.iPhone.size, theme: .dark)
            vc2.refreshControl.sendActions(for: .valueChanged)
            await waitUntil { collector.calls >= 1 }
            vc2.view.layoutIfNeeded()
        }
        for _ in 0..<200 where weakVC != nil { await Task.yield() }
        XCTAssertNil(weakVC, "no timer or poll retains the VC")
        collector.releaseHeldCall()
    }

    func testServerInfoFitsNarrowWidthAtAccessibilityExtraLarge() async throws {
        let live = LiveTaskStatusModel(
            hostId: "host", hostName: "Mac mini", canStart: true,
            bridge: UIKitLiveBridge(
                LiveTaskActivityState(
                    supported: true, enabled: true, activityId: "id",
                    hostId: "host", hostName: "Mac mini", phase: "ready",
                    pushToStart: true, startToken: String(repeating: "c", count: 64))),
            relay: UIKitLiveRelay(), store: MemoryLiveTaskStatusStore())
        await live.refresh()
        let model = ServerInfoModel(
            target: ServerInfoTarget(
                id: "host", name: "Mac mini", address: "mini.local", keyKind: .none),
            collector: UIKitStatusCollector(), gate: UIKitStatusGate(),
            initialStatus: .online(sampleSnapshot()))
        let vc = ServerInfoViewController(
            theme: .shinphonyDark, model: model, liveModel: live)
        HostRender.host(
            vc, size: CGSize(width: 320, height: 3000), theme: .dark,
            contentSizeCategory: .accessibilityExtraLarge)
        vc.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        assertNothingTruncated(vc, width: 320)
    }

    func testHelpPageFitsNarrowScreenAtLargeTextSize() throws {
        let vc = HelpAndPrivacyViewController(theme: .shinphonyDark, appVersion: "1.3.0", appBuild: "229")
        HostRender.host(
            vc, size: CGSize(width: 320, height: 3000), theme: .dark,
            contentSizeCategory: .accessibilityExtraLarge)
        vc.view.layoutIfNeeded()
        XCTAssertFalse(vc.view.hasAmbiguousLayout)
        assertNothingTruncated(vc, width: 320)
    }

    func testHostRendersFourCombinations() async throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        let serverModel = ServerInfoModel(
            target: ServerInfoTarget(
                id: "host", name: "Mac mini", address: "mini.local", keyKind: .none),
            collector: UIKitStatusCollector(), gate: UIKitStatusGate(),
            initialStatus: .online(sampleSnapshot()))
        let liveStore = MemoryLiveTaskStatusStore()
        await liveStore.setAuto(hostId: "host", on: true)
        await liveStore.setSentStartToken(String(repeating: "c", count: 64))
        let liveModel = LiveTaskStatusModel(
            hostId: "host", hostName: "Mac mini", canStart: true,
            bridge: UIKitLiveBridge(
                LiveTaskActivityState(
                    supported: true, enabled: true, activityId: "id",
                    hostId: "host", hostName: "Mac mini", phase: "ready",
                    pushToStart: true, startToken: String(repeating: "c", count: 64))),
            relay: UIKitLiveRelay(), store: liveStore)
        await liveModel.refresh()

        var written = 0
        for (themeName, theme, hostTheme) in themes {
            let support = SupportDiagnosticsViewController(
                theme: theme,
                diagnostics: diagnosticsFixture(),
                trace: traceFixture(),
                now: { self.now },
                copyText: { _ in })
            let supportData = try HostRender.png(
                of: support, size: HostRender.Device.iPhone.size,
                theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(supportData.count, 3000)
            let server = ServerInfoViewController(
                theme: theme, model: serverModel, liveModel: liveModel)
            let serverData = try HostRender.png(
                of: server, size: HostRender.Device.iPhone.size,
                theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(serverData.count, 3000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(
                    supportData, name: "nr77-support-diagnostics-\(themeName)", to: directory)
                try HostRender.write(
                    serverData, name: "nr77-server-info-\(themeName)", to: directory)
                written += 2
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 4) }
    }
}
#endif
