#if canImport(UIKit)
import AppCore
import Foundation
import HostRender
import Inventory
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class QuickSwitcherAtlasRenderTests: XCTestCase {
    private let fixedNow = Date(timeIntervalSince1970: 1_795_000_000)

    private func syntheticSnapshot(theme: ShinTheme, title: String) -> UIImage {
        let size = CGSize(width: 320, height: 200)
        let format = UIGraphicsImageRendererFormat()
        format.opaque = true
        format.scale = 2
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            theme.terminal.background.uiColor.setFill()
            ctx.cgContext.fill(CGRect(origin: .zero, size: size))
            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                .foregroundColor: theme.accent.uiColor,
            ]
            ("$ \(title)\n✓ 25 passed (1.1s)" as NSString).draw(at: CGPoint(x: 16, y: 20), withAttributes: attrs)
        }
    }

    func testSwitcherCardNestedSwitcherAndStaleDashboardDarkLightDefaultAX3() throws {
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

        for (tName, theme, hostTheme) in themes {
            for (cName, category) in categories {
                let suffix = "\(tName)-\(cName)"

                // 1. S1+ Switcher Card (5 rich sessions + Previous + Needs You + Offline)
                let coordinator = OpenSession(
                    id: "cl-search", serverID: "prod", title: "cl · add search to notes",
                    target: RemoteSessionTarget(manager: .hc, name: "t1"), status: .connected)
                let tree = HerdrTreeStore()
                let rows = HcProvider.parseListJSON("""
                {"terminals":[
                    {"address":"t1","name":"cl · add search to notes","status":"working"},
                    {"address":"t2","name":"review","parent":"t1","status":"blocked"},
                    {"address":"t3","name":"test-runner","parent":"t1","status":"working"}
                ]}
                """)
                if let target = coordinator.target {
                    tree.record(rows: rows, for: target, serverID: "prod", source: .discoveryRead, startedEpoch: tree.beginEpoch())
                }
                let sessions = [
                    coordinator,
                    OpenSession(id: "work", serverID: "prod", title: "work",
                                target: RemoteSessionTarget(manager: .tmux, name: "work"), status: .connected),
                    OpenSession(id: "review", serverID: "prod", title: "review · PR #1024",
                                target: RemoteSessionTarget(manager: .hc, name: "t2", hcParent: "t1"), status: .connected),
                    OpenSession(id: "api-logs", serverID: "staging", title: "api-logs (offline)",
                                target: RemoteSessionTarget(manager: .tmux, name: "api-logs"), status: .disconnected),
                    OpenSession(id: "deploy-check", serverID: "lab", title: "deploy-check", status: .connected),
                ]
                var latch = SessionWorkingSetLatch()
                let proj = QuickSwitcherRailProjection.build(
                    openSessions: sessions, currentID: coordinator.id, previousID: "work",
                    treeStore: tree, latch: &latch, needsYouIDs: ["review"])
                let snap = syntheticSnapshot(theme: theme, title: "swift test")
                let previews: [String: QuickSwitcherRailPreview] = [
                    "work": QuickSwitcherRailPreview(image: snap, capturedAt: fixedNow.addingTimeInterval(-90), isOffline: false),
                    "api-logs": QuickSwitcherRailPreview(image: snap, capturedAt: fixedNow.addingTimeInterval(-600), isOffline: true),
                ]

                let cardBackdrop = UIViewController()
                cardBackdrop.view.backgroundColor = theme.terminal.background.uiColor
                let card = QuickSwitcherRailOverlayController(
                    theme: theme,
                    glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
                card.configuration = QuickSwitcherRailConfiguration(topExclusion: 96, bottomExclusion: 92, isTerminalVisible: true)
                card.update(projection: proj, previews: previews, now: fixedNow)
                card.attach(to: cardBackdrop, host: cardBackdrop.view)
                _ = HostRender.host(cardBackdrop, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                card.reveal(from: CGRect(x: 337, y: 760, width: 44, height: 44), animated: false)
                try emit("atlas-home-switcher-card-\(suffix)", cardBackdrop, hostTheme, category)

                // 2. D5 Single-session honest empty card
                var singleLatch = SessionWorkingSetLatch()
                let singleProj = QuickSwitcherRailProjection.build(
                    openSessions: [coordinator], currentID: coordinator.id, previousID: nil,
                    treeStore: tree, latch: &singleLatch, needsYouIDs: [])
                let singleBackdrop = UIViewController()
                singleBackdrop.view.backgroundColor = theme.terminal.background.uiColor
                let singleCard = QuickSwitcherRailOverlayController(
                    theme: theme,
                    glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false))
                singleCard.configuration = QuickSwitcherRailConfiguration(topExclusion: 96, bottomExclusion: 92, isTerminalVisible: true)
                singleCard.update(projection: singleProj, previews: [:], now: fixedNow)
                singleCard.attach(to: singleBackdrop, host: singleBackdrop.view)
                _ = HostRender.host(singleBackdrop, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                singleCard.reveal(from: CGRect(x: 337, y: 760, width: 44, height: 44), animated: false)
                try emit("atlas-home-switcher-card-single-\(suffix)", singleBackdrop, hostTheme, category)

                // 3. Nested Session Switcher (depth=1 leaves + duplicate title disambiguation)
                let nestedSessions: [SwitcherSession] = [
                    SwitcherSession(id: "prod-coord", name: "fieldnotes", hostName: "Production", isConnected: true, isCurrent: true,
                                    agent: "claude", statusWord: "Working", timeText: "1m", focusedAt: fixedNow.addingTimeInterval(-30),
                                    serverID: "prod", address: "t1", disambiguator: "Production · t1"),
                    SwitcherSession(id: "prod-leaf-1", name: "ui-atlas-worker", hostName: "Production", isConnected: true, isCurrent: false,
                                    agent: "claude", statusWord: "Needs you", tone: .warning, timeText: "2m", needsYou: true,
                                    focusedAt: fixedNow.addingTimeInterval(-120), serverID: "prod",
                                    parentSessionID: "prod-coord", ancestry: ["fieldnotes"], address: "t9"),
                    SwitcherSession(id: "staging-dup", name: "fieldnotes", hostName: "Staging", isConnected: true, isCurrent: false,
                                    agent: "codex", statusWord: "Working", timeText: "5m", focusedAt: fixedNow.addingTimeInterval(-300),
                                    serverID: "staging", address: "t1", disambiguator: "Staging · t1"),
                ]
                let switcher = SessionSwitcherViewController(theme: theme, sessions: nestedSessions, currentID: "prod-coord")
                try emit("atlas-home-switcher-nested-\(suffix)", UINavigationController(rootViewController: switcher), hostTheme, category)

                // 4. Home Dashboard (<hc> Needs You + failed card + stale "as of 3m" host)
                let prodServer = ServerProfile(id: "prod", name: "Production", host: "prod.example.internal", port: 22, username: "me")
                let stgServer = ServerProfile(id: "staging", name: "Staging", host: "staging.example.internal", port: 22, username: "me")
                let input = HomeListInput(
                    entries: [
                        AgentEntry(
                            conversation: AgentConversation(
                                id: "cl-hc", title: "cl · ui-atlas-worker", mux: "hc", group: AgentGroup(name: "fieldnotes"),
                                directory: "/home/me/fieldnotes", agent: "claude", state: .question, stateSource: .hook,
                                since: fixedNow.addingTimeInterval(-90),
                                message: "<hc from=\"t7 reviewer\" reach=\"hc send t7\">Approve Light + AX3 HostRender screenshots?</hc>"),
                            hostId: "prod", hostName: "Production"),
                        AgentEntry(
                            conversation: AgentConversation(
                                id: "cx-fail", title: "cx · migrate-schema", mux: "hc", group: AgentGroup(name: "billing"),
                                directory: "/home/me/billing", agent: "codex", state: .failed, stateSource: .hook,
                                since: fixedNow.addingTimeInterval(-180),
                                message: "Migration 0043_audit_index failed: lock timeout after 30s"),
                            hostId: "staging", hostName: "Staging"),
                    ],
                    tree: ConversationTree(machines: [
                        TreeMachine(server: prodServer, connected: true, stateLabel: "Connected", groups: [
                            TreeGroup(id: "g-prod", label: "fieldnotes", kind: .hcSpace, conversations: [
                                TreeConversation(id: "cl-hc", title: "cl · ui-atlas-worker", agent: "claude", activity: "blocked",
                                                 updatedAt: fixedNow.addingTimeInterval(-90), isOpen: true,
                                                 panes: [TreePane(id: "p1", title: "zsh", directory: "/home/me/fieldnotes", active: true)]),
                            ]),
                        ]),
                        TreeMachine(server: stgServer, connected: false, stateLabel: "As of 3m", groups: [
                            TreeGroup(id: "g-stg", label: "billing", kind: .hcSpace, conversations: [
                                TreeConversation(id: "cx-fail", title: "cx · migrate-schema", agent: "codex", activity: "failed",
                                                 updatedAt: fixedNow.addingTimeInterval(-180), isOpen: false,
                                                 panes: [TreePane(id: "p2", title: "zsh", directory: "/home/me/billing", active: true)]),
                            ]),
                        ]),
                    ]),
                    hostNotes: [
                        AgentHostNote(hostId: "staging", hostName: "Staging", state: .notSeenRecently,
                                      lastSeen: fixedNow.addingTimeInterval(-180)),
                    ],
                    computers: [
                        HomeComputerInput(id: "prod", name: "Production", stateLabel: "1 needs you · connected"),
                        HomeComputerInput(id: "staging", name: "Staging", stateLabel: "as of 3m"),
                    ],
                    lastSeen: ["staging": fixedNow.addingTimeInterval(-180)],
                    now: fixedNow,
                    compact: true,
                    expandedMachines: ["prod", "staging"])
                let dash = HomeListViewController(theme: theme, input: input)
                try emit("atlas-home-dashboard-hc-stale-\(suffix)", UINavigationController(rootViewController: dash), hostTheme, category)
            }
        }
    }
}
#endif
