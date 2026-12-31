import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// Wave F3b (#753) tier A renders: every page this wave changes, iPhone + iPad × Light/Dark × Default/AX3.
@MainActor
final class F3bRenderTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func matrix(_ page: String, _ make: (ShinTheme, UIContentSizeCategory) -> UIViewController) throws -> Int {
        var written = 0
        for (device, size) in [("iphone", CGSize(width: 393, height: 852)), ("ipad", CGSize(width: 704, height: 760))] {
            for (themeName, theme) in [("light", ShinTheme.appLight), ("dark", ShinTheme.appDark)] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    let data = try HostRender.png(of: make(theme, category), size: size, theme: theme.isDark ? .dark : .light,
                                                  contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 3000, page)
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(data, name: "f3b-\(page)-\(device)-\(themeName)-\(sizeName)", to: directory)
                        written += 1
                    }
                }
            }
        }
        return written
    }

    func testF3bRenders() throws {
        var written = 0
        written += try matrix("switcher") { theme, _ in
            SessionSwitcherViewController(theme: theme, sessions: SwitcherR3bUIKitTests.sessions(), currentID: "fix")
                .makeSheet(regularWidth: false)
        }
        written += try matrix("switcher-empty") { theme, _ in
            SessionSwitcherViewController(theme: theme, sessions: [], currentID: nil).makeSheet(regularWidth: false)
        }
        written += try matrix("home-no-results") { theme, _ in
            let conv = HomeTestSupport.treeConversation("t1", title: "Fix login redirect")
            let machine = HomeTestSupport.treeMachine("s1", "Mac mini", groups: [
                TreeGroup(id: "g1", label: "shinphony", kind: .hcSpace, conversations: [conv]),
            ])
            let vc = HomeListViewController(theme: theme)
            vc.apply(HomeTestSupport.input(tree: ConversationTree(machines: [machine]), expandedMachines: ["s1"]))
            vc.loadViewIfNeeded()
            vc.search("staging")
            return vc
        }
        written += try matrix("new-session") { theme, _ in
            let probe = NewSessionProbe(
                supportedKinds: [.herdr, .rex, .tmux],
                herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 1), HerdrSpace(id: "sp2", name: "notes", live: 1)],
                tmuxSessions: ["main"])
            let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                        nowMillis: { 1_763_250_000_000 })
            // The opaque fallback: `layer.render` cannot draw the system glass the host would pick (F3b round 2).
            return NewSessionViewController(theme: theme, model: model, creator: FakeNewSessionCreator(), computerName: "Mac mini",
                                            glassEnvironment: F3bRound2UIKitTests.opaque)
        }
        written += try matrix("capsule") { theme, _ in
            let host = UIViewController()
            host.view.backgroundColor = theme.canvas.uiColor
            let capsule = NeedsYouCapsuleViewController(
                theme: theme, seenMarker: FakeSeenMarker(), hapticSink: FakeWarningHaptic(), announcer: FakeAnnouncer(),
                scheduler: FakeHoldScheduler().schedule, reduceMotionProvider: { false })
            host.addChild(capsule)
            capsule.view.translatesAutoresizingMaskIntoConstraints = false
            // The overlay as the App builds it: no height of its own; tinted here so its extent shows.
            let overlay = UIView()
            overlay.translatesAutoresizingMaskIntoConstraints = false
            overlay.backgroundColor = theme.text.withAlpha(0.06).uiColor
            host.view.addSubview(overlay)
            overlay.addSubview(capsule.view)
            NSLayoutConstraint.activate([
                overlay.topAnchor.constraint(equalTo: host.view.safeAreaLayoutGuide.topAnchor),
                overlay.leadingAnchor.constraint(equalTo: host.view.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: host.view.trailingAnchor),
                capsule.view.topAnchor.constraint(equalTo: overlay.topAnchor),
                capsule.view.leadingAnchor.constraint(equalTo: overlay.leadingAnchor),
                capsule.view.trailingAnchor.constraint(equalTo: overlay.trailingAnchor),
                capsule.view.bottomAnchor.constraint(equalTo: overlay.bottomAnchor),
            ])
            capsule.didMove(toParent: host)
            capsule.show(NeedsYouAnnouncement(pending: [AgentEntry(
                conversation: AgentConversation(
                    id: "c_a", title: "Fix login redirect", mux: "hc", directory: "/Users/me/repos/Shinphony",
                    agent: "claude", state: .question, stateSource: .hook, since: Self.now,
                    message: "Which of the two branches should I rebase onto before I continue?"),
                hostId: "s1", hostName: "Mac mini")]), animated: false)
            return host
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 40) }
    }
}
#endif
