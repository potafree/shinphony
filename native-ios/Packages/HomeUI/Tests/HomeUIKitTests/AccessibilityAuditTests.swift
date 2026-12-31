#if canImport(UIKit)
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
final class AccessibilityAuditTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func entries() -> [AgentEntry] {
        [
            AgentEntry(
                conversation: AgentConversation(
                    id: "a", title: "Fix the login redirect and long session title",
                    mux: "hc", group: AgentGroup(name: "shinphony"),
                    directory: "/Users/me/repos/Shinphony", agent: "claude", state: .question,
                    stateSource: .hook, since: now.addingTimeInterval(-120),
                    message: "Which mailbox should the report use?"),
                hostId: "s1", hostName: "Mac mini", asOf: now),
            AgentEntry(
                conversation: AgentConversation(
                    id: "b", title: "Refine the Git diff view", mux: "hc", agent: "codex",
                    state: .working, stateSource: .hook, since: now.addingTimeInterval(-60)),
                hostId: "s1", hostName: "Mac mini", asOf: now),
        ]
    }

    private func treeInput() -> HomeListInput {
        let server = ServerProfile(
            id: "s1", name: "Mac mini with a longer name", host: "mac-mini.local", port: 22, username: "me")
        let conv = TreeConversation(id: "t1", title: "Fix login redirect", activity: "Waiting for approval",
                                    message: "The agent asked a long question about which branch to use.")
        let machine = TreeMachine(
            server: server, connected: true, stateLabel: "Connected",
            groups: [TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv])])
        return HomeListInput(
            tree: ConversationTree(machines: [machine]), now: now, expandedMachines: ["s1"])
    }

    private func homeVC(input: HomeListInput, theme: ShinTheme = .shinphonyDark) -> HomeListViewController {
        let vc = HomeListViewController(theme: theme)
        vc.apply(input)
        return vc
    }

    private func sessions() -> [SwitcherSession] {
        [
            SwitcherSession(id: "a", name: "Alpha with a longer session name", hostName: "Mac mini"),
            SwitcherSession(id: "b", name: "Beta", hostName: "devbox"),
            SwitcherSession(id: "c", name: "Gamma", hostName: "Mac mini"),
        ]
    }

    private func newSessionVC() -> NewSessionViewController {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "project-with-a-long-name", live: 1)],
            tmuxSessions: ["main", "work"])
        let model = NewSessionModel(
            probe: probe, operationId: "0123456789abcdef0123456789abcdef", nowMillis: { 1_763_250_000_000 })
        return NewSessionViewController(
            theme: .shinphonyDark, model: model, creator: FakeNewSessionCreator(), onCreated: nil, presentFolderPicker: nil)
    }

    private func capsuleVC(theme: ShinTheme = .shinphonyDark) -> NeedsYouCapsuleViewController {
        let vc = NeedsYouCapsuleViewController(
            theme: theme, watcher: NeedsYouWatcher(), seenMarker: FakeSeenMarker(),
            onOpen: nil, onOpenList: nil, hapticSink: FakeWarningHaptic(),
            announcer: FakeAnnouncer(), scheduler: FakeHoldScheduler().schedule, holdFor: 6,
            reduceMotionProvider: { true })
        vc.show(NeedsYouAnnouncement(pending: [entries()[0]]), animated: false)
        return vc
    }

    func testHomeScreensHaveNoAX3OrAX5Violations() {
        assertClean(AccessibilityAudit.matrix("home-list-entries") {
            self.homeVC(input: HomeListInput(entries: self.entries(), now: self.now))
        })
        assertClean(AccessibilityAudit.matrix("home-list-tree") {
            self.homeVC(input: self.treeInput())
        })
        assertClean(AccessibilityAudit.matrix("home-list-empty") {
            self.homeVC(input: HomeListInput(now: self.now))
        })
        assertClean(AccessibilityAudit.matrix("home-switcher") {
            SessionSwitcherViewController(
                theme: .shinphonyDark, sessions: self.sessions(), currentID: "a")
        })
        assertClean(AccessibilityAudit.matrix("home-new-session") {
            self.newSessionVC()
        })
        assertClean(AccessibilityAudit.matrix("home-needs-you-capsule") {
            self.capsuleVC()
        })
    }

    func testHostRendersNR78AX3HomeScenes() throws {
        var written = 0
        for (name, theme, hostTheme) in [
            ("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
            ("light", ShinTheme.solarizedLight, HostRender.Theme.light),
        ] {
            let vc = homeVC(input: HomeListInput(entries: entries(), now: now), theme: theme)
            let png = try HostRender.png(
                of: vc, size: HostRender.Device.iPhone.size, theme: hostTheme,
                contentSizeCategory: .accessibilityExtraLarge)
            XCTAssertGreaterThan(png.count, 3000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "nr78-home-\(name)", to: directory)
                written += 1
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 2) }
    }
}
#endif
