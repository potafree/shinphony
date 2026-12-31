#if canImport(UIKit)
import AppCore
import Foundation
import HostRender
import Sessions
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

private struct AtlasStubVoiceService: VoiceCloudServing {
    func transcribe(_ settings: VoiceSettings, wav: Data) async throws -> String { "" }
    func postProcess(_ settings: VoiceSettings, style: VoiceStyle, transcript: String) async throws -> VoicePostResult {
        VoicePostResult(text: transcript, timedOut: false)
    }
}

@MainActor
final class TerminalAtlasRichRenderTests: XCTestCase {
    func testTerminalRichAtlasSheetsDarkLightDefaultAX3() throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraLarge),
        ]

        func emit(_ name: String, _ vc: UIViewController, _ hostTheme: HostRender.Theme, _ category: UIContentSizeCategory) throws {
            let data = try HostRender.png(
                of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category
            )
            XCTAssertGreaterThan(data.count, 3000, name)
            if let dir = HostRender.outputDirectory {
                try HostRender.write(data, name: name, to: dir)
            }
        }

        let hcText = """
        <hc from="t7 reviewer" reach="hc send t7 --reply-to t2q1">
        UI Atlas 覆盖检查已完成 ✅

        发现 3 项高价值改进：
        1. `files-preview-markdown-rich` 补齐 GFM 表格、5 种 Callout 与双 Mermaid 图表；
        2. `server-host-key-changed` 覆盖 `.replaces` 高危告警样式；
        3. 所有场景同时在 Dark/Light 与 Default/AX3 下通过 Tier A HostRender 验收。
        </hc>
        """

        let leaf = RemoteSessionTarget(
            manager: .hc, name: "t9", directory: "/home/me/fieldnotes", agent: "claude",
            hcCoreId: "core1", hcParent: "t4", hcState: "live",
            hcName: "ui-atlas-worker", displayName: "ui-atlas-worker")
        let rows = HcProvider.parseListJSON("""
        {"terminals":[
            {"address":"t1","name":"root-orchestrator","status":"working"},
            {"address":"t4","name":"release-manager","parent":"t1","status":"working"},
            {"address":"t9","name":"ui-atlas-worker","parent":"t4","status":"working"},
            {"address":"t10","name":"carbon-review","parent":"t4","status":"blocked"},
            {"address":"t11","name":"widget-catalog","parent":"t4","status":"working"},
            {"address":"t12","name":"l10n-audit","parent":"t4","status":"done"}
        ]}
        """)
        let tree = HerdrTreeStore()
        tree.record(rows: rows, for: leaf, serverID: "prod", source: .discoveryRead, startedEpoch: tree.beginEpoch())
        let orientContext = HerdrOrientationContext(
            target: leaf,
            serverID: "prod",
            treeStore: tree,
            labels: ["hc.brief": "Rendering Tier A HostRender fixtures for FilesUI, GitUI, ServerUI, and NotifyUI"])

        for (tName, theme, hostTheme) in themes {
            for (cName, category) in categories {
                let suffix = "\(tName)-\(cName)"

                // 1. HcMessageInspectSheet (CJK + emoji + <hc> reach)
                let inspect = try XCTUnwrap(HcMessageInspectSheet(text: hcText, theme: theme))
                try emit("atlas-terminal-hc-inspect-\(suffix)", inspect, hostTheme, category)

                // 2. HerdrOrientationPopoverController (3-hop ancestry + 3 siblings + hc.brief)
                let orient = HerdrOrientationPopoverController(context: orientContext, theme: theme)
                try emit("atlas-terminal-herdr-orientation-\(suffix)", orient, hostTheme, category)

                // 3. VoicePreviewSheetViewController (rewritten diff + styles bar + status note)
                var voiceSettings = VoiceSettings()
                voiceSettings.postEnabled = true
                voiceSettings.postBaseUrl = "https://api.example.internal/v1"
                voiceSettings.postModel = "gpt-5-mini"
                voiceSettings.postKey = "demo-key"
                let style = VoiceSettings.builtInStyles.count > 1 ? VoiceSettings.builtInStyles[1] : VoiceSettings.builtInStyles[0]
                let voice = VoicePreviewSheetViewController(
                    theme: theme,
                    result: VoiceResult(
                        original: "uh hey can you please uh update the file preview tests to include like markdown tables and mermaid errors",
                        text: "Update FilePreviewRenderTests to cover:\n- GFM tables and malformed Mermaid fallback\n- Dark and Light themes at Default and AX3",
                        style: style,
                        settings: voiceSettings,
                        note: "Polished with \(style.name) · 3 filler phrases removed"),
                    service: AtlasStubVoiceService(),
                    target: "Production · fieldnotes",
                    glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false),
                    onInsert: { _, _ in nil })
                try emit("atlas-terminal-voice-rewritten-\(suffix)", UINavigationController(rootViewController: voice), hostTheme, category)

                // 4. KeyBarSettingsViewController (3-pinned cap + 3 custom actions)
                let customs = [
                    TerminalCustomAction(id: "atlas-test", label: "swift test", kind: .text, text: "swift test", appendEnter: true),
                    TerminalCustomAction(id: "atlas-status", label: "git status", kind: .text, text: "git status -sb", appendEnter: true),
                    TerminalCustomAction(id: "atlas-lint", label: "review lint", kind: .text, text: "python3 tool/review_lint.py", appendEnter: true),
                ]
                let kbModel = KeyBarSettingsModel(snapshot: KeyBarSettingsSnapshot(
                    activeRawNames: KeyBarSettingsSnapshot.defaults.activeRawNames + customs.map { "custom:\($0.id)" },
                    customActions: customs,
                    pinnedRawNames: [
                        TerminalAccessoryAction.switcher.rawValue,
                        TerminalAccessoryAction.voice.rawValue,
                        TerminalAccessoryAction.enter.rawValue,
                    ]))
                let kbVC = KeyBarSettingsViewController(theme: theme, model: kbModel)
                try emit("atlas-terminal-keybar-pinned-full-\(suffix)", UINavigationController(rootViewController: kbVC), hostTheme, category)

                // 5. HerdrHelpersViewController (<hc> header cleaning + scrolled-up ↓ Latest pill)
                let nowMs = 1_766_000_000_000
                let root = "t2q1"
                let hcMsg = "<hc from=\"t2q1 sms\" reach=\"hc send t2q1\">Tier A HostRender parity check ready — please review new PNG fixtures.</hc>"
                let helper = RemoteSessionTarget(
                    manager: .hc, name: "devbox/t92", directory: "~/repos/fieldnotes", agent: "claude",
                    activity: "blocked", hcCoreId: "core1", hcCreatedMs: nowMs - 420_000, hcPid: 8821,
                    hcParent: root, hcMessage: hcMsg, hcState: "live", hcStatusMs: nowMs - 15_000,
                    hcName: "atlas-rich-fixtures", displayName: "atlas-rich-fixtures")
                let subtree = HerdrHelperSubtree.build(rootAddress: root, terminals: [helper], nowMs: nowMs)
                let list = HcListResult(
                    entries: [
                        HcListEntry(
                            target: helper,
                            status: HcStatusDetail(app: "claude", state: "blocked", kind: "question",
                                                   msg: hcMsg, title: "Awaiting Impeccable check", progress: nil),
                            template: nil),
                    ],
                    hiddenFinished: 4,
                    machines: [HcMachineView(name: "devbox", host: "devbox", id: "3fb8a0c0", state: "connected", version: "0.1.16")])
                var reads = HerdrReadCache()
                let lines = (1...80).map { "[\(String(format: "%02d", $0))/80] Rendered host fixture batch #\($0) — 0 clipping defects" }
                reads.put(helper.name, HcReadResult(text: lines.joined(separator: "\n"), complete: false, how: "stitched", why: nil))
                let helpersVC = HerdrHelpersViewController(
                    theme: theme, rootAddress: root, initialSelection: helper.name,
                    glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
                helpersVC.announce = { _ in }
                helpersVC.setPollStatus("Live · 2s")
                helpersVC.apply(subtree: subtree, list: list, reads: reads)
                _ = HostRender.host(helpersVC, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                helpersVC.transcriptCard.textView.setContentOffset(.zero, animated: false)
                helpersVC.transcriptCard.latestButton.isHidden = false
                try emit("atlas-terminal-helpers-hc-scrolled-\(suffix)", helpersVC, hostTheme, category)
            }
        }
    }
}
#endif
