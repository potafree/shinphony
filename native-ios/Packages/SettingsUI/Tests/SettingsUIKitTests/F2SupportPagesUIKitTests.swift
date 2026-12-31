#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinStore
import ShinTrace
import UIKit
import XCTest
@testable import SettingsUI

/// F2 (#752): Help & privacy, Support diagnostics and Server info are standard `.insetGrouped` Settings pages
/// (spec §2.2): no hand-drawn second title or Close, no pill segments, no all-caps labels, and About is merged
/// into Help & privacy.
@MainActor
final class F2SupportPagesUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let tall = CGSize(width: 393, height: 1600)

    // MARK: helpers

    private func descendants(of view: UIView) -> [UIView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }

    private func table(in vc: UIViewController) throws -> UITableView {
        try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UITableView }.first, "no grouped table")
    }

    private func cell(_ identifier: String, in vc: UIViewController) -> UITableViewCell? {
        vc.view.layoutIfNeeded()
        return descendants(of: vc.view).compactMap { $0 as? UITableViewCell }
            .first { $0.accessibilityIdentifier == identifier }
    }

    private func texts(in view: UIView) -> [String] {
        descendants(of: view).compactMap { ($0 as? UILabel)?.text }.filter { !$0.isEmpty }
    }

    private func tap(_ identifier: String, in vc: UIViewController,
                     file: StaticString = #filePath, line: UInt = #line) throws {
        let table = try table(in: vc)
        let cell = try XCTUnwrap(cell(identifier, in: vc), "no row \(identifier)", file: file, line: line)
        let index = try XCTUnwrap(table.indexPath(for: cell), file: file, line: line)
        table.delegate?.tableView?(table, didSelectRowAt: index)
        table.layoutIfNeeded()
    }

    private func headerTexts(in vc: UIViewController) throws -> [String] {
        let table = try table(in: vc)
        return (0..<table.numberOfSections).compactMap { section in
            table.dataSource?.tableView?(table, titleForHeaderInSection: section)
                ?? table.delegate?.tableView?(table, viewForHeaderInSection: section).map { texts(in: $0).joined() }
        }
    }

    private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
        for _ in 0..<1000 {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        XCTFail("condition never met")
    }

    private func assertNoCapsLabels(_ vc: UIViewController, file: StaticString = #filePath, line: UInt = #line) {
        for text in texts(in: vc.view) where text.count > 2 {
            let letters = text.filter(\.isLetter)
            guard letters.count > 2 else { continue }
            XCTAssertNotEqual(text, text.uppercased(), "all-caps label: \(text)", file: file, line: line)
        }
    }

    private func diagnosticsFixture() -> SupportDiagnostics {
        let diagnostics = SupportDiagnostics(platform: "ios", buildMode: "debug")
        diagnostics.record(.ssh, .connected)
        diagnostics.recordSsh(1, stage: .authenticated, role: .target)
        return diagnostics
    }

    private func traceFixture() -> TapTrace {
        let now = self.now
        let trace = TapTrace(clock: { now })
        trace.record(.tapNotification, event: "private-host.local", data: ["host": .string("private-host.local")])
        return trace
    }

    private func snapshot() -> HardwareStatusSnapshot {
        HardwareStatusSnapshot(
            hostname: "Mac mini", osInfo: "Darwin 25.0", uptime: "up 2 days, 3:00",
            workingDirectory: "/Users/tester/project", loadAverage: "0.42 0.38 0.30",
            memoryUsage: "4.2 / 8.0 GB", diskUsage: "38 / 120 GB (32%)", checkedAt: now)
    }

    private func serverModel() -> ServerInfoModel {
        ServerInfoModel(
            target: ServerInfoTarget(id: "host", name: "Mac mini", address: "mini.local", keyKind: .none),
            collector: UIKitStatusCollector(), gate: UIKitStatusGate(), initialStatus: .online(snapshot()))
    }

    // MARK: Help & privacy

    func testHelpIsAGroupedListWithVersionLinksAndTools() throws {
        let vc = HelpAndPrivacyViewController(theme: .appLight, appVersion: "1.3.0", appBuild: "229")
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        HostRender.host(nav, size: tall, theme: .light)

        XCTAssertTrue((vc as UIViewController) is SettingsListViewController)
        XCTAssertEqual(try table(in: vc).style, .insetGrouped)
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertTrue(descendants(of: vc.view).allSatisfy { !($0 is ShinTextAction) }, "no bare text buttons")

        let brand = try XCTUnwrap(cell("help.brand", in: vc))
        XCTAssertTrue(texts(in: brand).contains("Shinphony"))
        XCTAssertTrue(texts(in: brand).contains { $0.contains("1.3.0 (229)") }, "the version About used to show")
        XCTAssertTrue(texts(in: brand).contains("By Potafree, LLC"))

        for id in ["help.privacy", "help.support", "help.sourceCode"] {
            let row = try XCTUnwrap(cell(id, in: vc), id)
            XCTAssertEqual(row.accessoryView?.accessibilityIdentifier, "help.external", "\(id) shows the opens-outside arrow")
            XCTAssertGreaterThanOrEqual(row.bounds.height, ShinHitSize.touch)
        }
        XCTAssertEqual(texts(in: try XCTUnwrap(cell("help.sourceCode", in: vc))), ["Source Code"])
        for id in ["help.diagnostics", "help.licences"] {
            let row = try XCTUnwrap(cell(id, in: vc), id)
            XCTAssertEqual(row.accessoryType, .disclosureIndicator, id)
            XCTAssertGreaterThanOrEqual(row.bounds.height, ShinHitSize.touch)
        }
        XCTAssertEqual(texts(in: try XCTUnwrap(cell("help.diagnostics", in: vc))), ["Support diagnostics"])
        XCTAssertEqual(texts(in: try XCTUnwrap(cell("help.licences", in: vc))), ["Open-source licenses"])
        // One left edge for every row title (the screenshot had left-aligned links above centred buttons).
        let edges = try ["help.privacy", "help.support", "help.sourceCode", "help.diagnostics", "help.licences"].map { id -> CGFloat in
            let row = try XCTUnwrap(cell(id, in: vc))
            let label = try XCTUnwrap(descendants(of: row).compactMap { $0 as? UILabel }.first)
            return label.convert(label.bounds, to: vc.view).minX.rounded()
        }
        XCTAssertEqual(Set(edges).count, 1, "row titles share one leading edge: \(edges)")
    }

    func testHelpLinksOpenTheFixedPagesAndAFailureOffersTheAddress() async throws {
        var opened: [URL] = []
        var copied: [String] = []
        var succeed = true
        let vc = HelpAndPrivacyViewController(
            theme: .appDark, appVersion: "1.3.0", appBuild: "229",
            launcher: { url in opened.append(url); return succeed },
            copyText: { copied.append($0) })
        var pushedDiagnostics = 0, pushedLicences = 0
        vc.onOpenDiagnostics = { pushedDiagnostics += 1 }
        vc.onOpenLicences = { pushedLicences += 1 }
        HostRender.host(vc, size: tall, theme: .dark)

        try tap("help.privacy", in: vc)
        try tap("help.support", in: vc)
        try tap("help.sourceCode", in: vc)
        await waitUntil { opened.count == 3 }
        XCTAssertEqual(opened, [AppInfoLinks.privacy, AppInfoLinks.support, AppInfoLinks.sourceCode])
        XCTAssertEqual(AppInfoLinks.sourceCode.absoluteString, "https://github.com/potafree/shinphony")
        XCTAssertNil(cell("help.fallback", in: vc))

        succeed = false
        try tap("help.privacy", in: vc)
        await waitUntil { self.cell("help.fallback", in: vc) != nil }
        let fallback = try XCTUnwrap(cell("help.fallback", in: vc))
        XCTAssertTrue(texts(in: fallback).contains { $0.contains("https://shinphony.app/privacy/") })
        try tap("help.fallback", in: vc)
        XCTAssertEqual(copied, ["https://shinphony.app/privacy/"])

        try tap("help.diagnostics", in: vc)
        try tap("help.licences", in: vc)
        XCTAssertEqual([pushedDiagnostics, pushedLicences], [1, 1])
    }

    // MARK: Settings root

    func testRootHasNoAboutRowGroupsRowsOnAPhoneAndKeepsTheVersionFooter() async throws {
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await appearance.load()
        let vc = SettingsRootViewController(theme: .appLight, model: appearance, appVersion: "1.3.0", appBuild: "229")
        vc.onNotifications = { _ in }
        vc.onSecurity = { _ in }
        vc.onDeviceKeys = { _ in }
        vc.onVoice = { _ in }
        vc.onHelp = { _ in }
        HostRender.host(vc, size: tall, theme: .light)

        XCTAssertNil(cell("settings.row.about", in: vc), "About is merged into Help & privacy")
        XCTAssertNil(cell("settings.row.pro", in: vc), "No Pro / IAP row in Settings root")
        let table = vc.tableView
        let groups = (0..<table.numberOfSections).map { section in
            (0..<table.numberOfRows(inSection: section)).map {
                vc.tableView(table, cellForRowAt: IndexPath(row: $0, section: section)).accessibilityIdentifier ?? ""
            }
        }
        XCTAssertEqual(groups, [
            ["settings.row.appearance", "settings.row.terminal", "settings.row.voice"],
            ["settings.row.notifications"],
            ["settings.row.security", "settings.row.deviceKeys"],
            ["settings.row.help"],
        ])
        let last = table.numberOfSections - 1
        XCTAssertEqual(vc.tableView(table, titleForFooterInSection: last), "Shinphony 1.3.0 (229)")
    }

    // MARK: Support diagnostics

    private func makeSupport(
        theme: ShinTheme = .appLight, trace: TapTrace? = nil,
        copy: @escaping (String) -> Void = { _ in }
    ) -> SupportDiagnosticsViewController {
        SupportDiagnosticsViewController(
            theme: theme, diagnostics: diagnosticsFixture(), trace: trace ?? traceFixture(),
            now: { self.now }, copyText: copy)
    }

    func testSupportDiagnosticsIsAGroupedListWithOneTitleAndNativeControls() throws {
        let vc = makeSupport()
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.pushViewController(vc, animated: false)
        HostRender.host(nav, size: tall, theme: .light)

        XCTAssertTrue((vc as UIViewController) is SettingsListViewController)
        XCTAssertEqual(try table(in: vc).style, .insetGrouped)
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .never)
        XCTAssertEqual(vc.title, "Support diagnostics")
        XCTAssertFalse(texts(in: vc.view).contains("Support diagnostics"), "the bar owns the title; none drawn in the page")
        XCTAssertNil(descendants(of: vc.view).first { $0.accessibilityIdentifier == "support.close" },
                     "pushed: the system Back button closes")
        XCTAssertNil(vc.navigationItem.rightBarButtonItem)
        XCTAssertTrue(descendants(of: vc.view).allSatisfy { !($0 is ShinPillSegment) && !($0 is ShinButtonBase) })
        let windows = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UISegmentedControl }.first)
        XCTAssertEqual(windows.numberOfSegments, TapTraceWindow.allCases.count)
        XCTAssertEqual(try headerTexts(in: vc), ["Diagnostic summary", "Tap trace"])
        assertNoCapsLabels(vc)
        for id in ["support.copySummary", "support.clear", "support.copyTrace", "support.exportTrace"] {
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(cell(id, in: vc), id).bounds.height, ShinHitSize.touch, id)
        }
    }

    func testSupportDiagnosticsPresentedAloneGetsADoneButton() throws {
        let vc = makeSupport()
        var closed = 0
        vc.onClose = { closed += 1 }
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: tall, theme: .light)
        let done = try XCTUnwrap(vc.navigationItem.rightBarButtonItem, "modal root: Done closes")
        XCTAssertEqual(done.accessibilityIdentifier, "support.done")
        XCTAssertTrue(vc.navigationItem.shinBarNeverMinimizes)
        vc.close()
        XCTAssertEqual(closed, 1)
    }

    func testSupportDiagnosticsRowsCopySwitchWindowAndConfirmInPlace() throws {
        var clipboard: [String] = []
        let vc = makeSupport(copy: { clipboard.append($0) })
        HostRender.host(vc, size: tall, theme: .light)

        let summary = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UITextView }
            .first { $0.accessibilityIdentifier == "support.summary" })
        XCTAssertTrue(summary.text.contains("shinphony-support-v1"))
        XCTAssertFalse(summary.text.contains("private-host.local"))
        XCTAssertEqual(texts(in: try XCTUnwrap(cell("support.traceCount", in: vc))), ["1 tap · 1 step"])

        try tap("support.copySummary", in: vc)
        XCTAssertTrue(try XCTUnwrap(clipboard.last).contains("shinphony-support-v1"))
        // The confirmation sits in the tapped row, so it cannot scroll out of sight (it was a label at the page end).
        XCTAssertTrue(texts(in: try XCTUnwrap(cell("support.copySummary", in: vc))).contains("Copied"))

        let windows = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UISegmentedControl }.first)
        windows.selectedSegmentIndex = 1
        windows.sendActions(for: .valueChanged)
        XCTAssertEqual(vc.selectedWindow, .day)
        XCTAssertFalse(texts(in: try XCTUnwrap(cell("support.copySummary", in: vc))).contains("Copied"))

        try tap("support.copyTrace", in: vc)
        XCTAssertTrue(try XCTUnwrap(clipboard.last).contains("\"app\""))
        XCTAssertTrue(texts(in: try XCTUnwrap(cell("support.copyTrace", in: vc))).contains("Copied"))

        try tap("support.clear", in: vc)
        XCTAssertTrue(texts(in: try XCTUnwrap(cell("support.clear", in: vc))).contains("Cleared"))
    }

    func testSupportDiagnosticsEmptyTraceDimsCopyAndExport() throws {
        let now = self.now
        var clipboard: [String] = []
        let vc = makeSupport(trace: TapTrace(clock: { now }), copy: { clipboard.append($0) })
        HostRender.host(vc, size: tall, theme: .light)
        XCTAssertEqual(texts(in: try XCTUnwrap(cell("support.traceCount", in: vc))), ["Nothing recorded in this window."])
        for id in ["support.copyTrace", "support.exportTrace"] {
            let row = try XCTUnwrap(cell(id, in: vc))
            XCTAssertTrue(row.accessibilityTraits.contains(.notEnabled), id)
            try tap(id, in: vc)
        }
        XCTAssertTrue(clipboard.isEmpty)
        try tap("support.copySummary", in: vc)
        XCTAssertEqual(clipboard.count, 1)
    }

    // MARK: Server info

    func testServerInfoIsAGroupedListWithOneTitleAndSentenceCaseHeaders() throws {
        let vc = ServerInfoViewController(theme: .appLight, model: serverModel())
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: tall, theme: .light)

        XCTAssertTrue((vc as UIViewController) is SettingsListViewController)
        XCTAssertEqual(try table(in: vc).style, .insetGrouped)
        XCTAssertEqual(vc.title, "Server info")
        XCTAssertFalse(texts(in: vc.view).contains("Server info"), "the bar owns the title; none drawn in the page")
        XCTAssertNil(descendants(of: vc.view).first { $0.accessibilityIdentifier == "serverInfo.close" })
        let done = try XCTUnwrap(vc.navigationItem.rightBarButtonItem, "sheet root: Done closes")
        XCTAssertEqual(done.accessibilityIdentifier, "serverInfo.done")
        XCTAssertTrue(vc.navigationItem.shinBarNeverMinimizes)
        XCTAssertEqual(try headerTexts(in: vc), ["Host"])
        assertNoCapsLabels(vc)

        let status = try XCTUnwrap(cell("serverInfo.statusCell", in: vc))
        XCTAssertTrue(texts(in: status).contains("Mac mini"))
        XCTAssertTrue(texts(in: status).contains("Online"))
        XCTAssertTrue(texts(in: try XCTUnwrap(cell("serverInfo.metric.os", in: vc))).contains("Darwin 25.0"))
        XCTAssertTrue(texts(in: try XCTUnwrap(cell("serverInfo.metric.disk", in: vc))).contains("38 / 120 GB (32%)"))
    }

    func testServerInfoCopiesTheAddressHostAndWorkingDirectory() throws {
        var clipboard: [String] = []
        let vc = ServerInfoViewController(theme: .appLight, model: serverModel(), copyText: { clipboard.append($0) })
        HostRender.host(vc, size: tall, theme: .light)
        try tap("serverInfo.address", in: vc)
        try tap("serverInfo.metric.host", in: vc)
        try tap("serverInfo.metric.workdir", in: vc)
        XCTAssertEqual(clipboard, ["mini.local", "Mac mini", "/Users/tester/project"])
        XCTAssertTrue(texts(in: try XCTUnwrap(cell("serverInfo.metric.workdir", in: vc))).contains("Copied"))
        XCTAssertFalse(texts(in: try XCTUnwrap(cell("serverInfo.metric.host", in: vc))).contains("Copied"),
                       "only the last copied row says so")
        // A value that is not an address or path is not a copy row.
        try tap("serverInfo.metric.uptime", in: vc)
        XCTAssertEqual(clipboard.count, 3)
    }

    /// Light: cards are white on the #F4F4F4 grouped page (they were white on white).
    func testLightCardsStandOutFromThePage() throws {
        let pages: [UIViewController] = [
            HelpAndPrivacyViewController(theme: .appLight, appVersion: "1.3.0", appBuild: "229"),
            makeSupport(),
            ServerInfoViewController(theme: .appLight, model: serverModel()),
        ]
        for vc in pages {
            HostRender.host(vc, size: tall, theme: .light)
            let page = try XCTUnwrap(vc.view.backgroundColor)
            let card = try XCTUnwrap(descendants(of: vc.view).compactMap { $0 as? UITableViewCell }.first?
                .backgroundConfiguration?.backgroundColor, "\(type(of: vc)) has no grouped cell")
            XCTAssertEqual(page.shinHex, ShinTheme.appLight.surfaceRaised.uiColor.shinHex, "\(type(of: vc)) page")
            XCTAssertEqual(card.shinHex, ShinTheme.appLight.raised.uiColor.shinHex, "\(type(of: vc)) card")
            XCTAssertNotEqual(page.shinHex, card.shinHex)
        }
    }

    // MARK: renders (tier A)

    /// iPhone + iPad × Light + Dark × Default + AX3 for the three pages and the Settings root: 32 images.
    func testHostRendersF2Matrix() async throws {
        let appearance = AppearanceSettingsModel(
            store: DefaultsAppearanceStore(store: DefaultsStore(backend: InMemoryDefaultsBackend())))
        await appearance.load()
        let liveStore = MemoryLiveTaskStatusStore()
        await liveStore.setAuto(hostId: "host", on: true)
        await liveStore.setSentStartToken(String(repeating: "c", count: 64))
        let live = LiveTaskStatusModel(
            hostId: "host", hostName: "Mac mini", canStart: true,
            bridge: UIKitLiveBridge(LiveTaskActivityState(
                supported: true, enabled: true, activityId: "id", hostId: "host", hostName: "Mac mini",
                phase: "ready", pushToStart: true, startToken: String(repeating: "c", count: 64))),
            relay: UIKitLiveRelay(), store: liveStore)
        await live.refresh()

        var written = 0
        for (device, size) in [("iphone", HostRender.Device.iPhone.size), ("ipad", HostRender.Device.iPad.size)] {
            for (themeName, theme, hostTheme) in [
                ("light", ShinTheme.appLight, HostRender.Theme.light), ("dark", ShinTheme.appDark, HostRender.Theme.dark),
            ] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                    let root = SettingsRootViewController(theme: theme, model: appearance, appVersion: "1.3.0", appBuild: "229")
                    root.onNotifications = { _ in }
                    root.onSecurity = { _ in }
                    root.onDeviceKeys = { _ in }
                    root.onVoice = { _ in }
                    root.onHelp = { _ in }
                    let pages: [(String, UIViewController)] = [
                        ("settings-root", root),
                        ("help", HelpAndPrivacyViewController(theme: theme, appVersion: "1.3.0", appBuild: "229")),
                        ("support", makeSupport(theme: theme)),
                        ("server-info", ServerInfoViewController(theme: theme, model: serverModel(), liveModel: live)),
                    ]
                    for (name, page) in pages {
                        let data = try HostRender.png(of: page, size: size, theme: hostTheme, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 3000, name)
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(data, name: "f2-\(name)-\(device)-\(themeName)-\(sizeName)", to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 32) }
    }
}

private extension UIColor {
    var shinHex: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%02X%02X%02X", Int((r * 255).rounded()), Int((g * 255).rounded()), Int((b * 255).rounded()))
    }
}
#endif
