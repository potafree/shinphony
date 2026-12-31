#if canImport(UIKit)
import Foundation
import HostRender
import Inventory
import Sessions
import ShinDesign
import ShinL10n
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

/// #906 PR 2 (criterion 2.3): Home (phone list and iPad dashboard), the session switcher, the Needs You capsule
/// and New session read English by default and relabel in place through `applyLanguage()`.
@MainActor
final class HomeL10nUIKitTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_763_250_000)

    override func setUp() async throws {
        try await super.setUp()
        ShinL10n.setLanguage(.english, notify: false)
    }

    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func entries() -> [AgentEntry] {
        [
            AgentEntry(
                conversation: AgentConversation(
                    id: "a", title: "Fix the login redirect", mux: "hc", group: AgentGroup(name: "shinphony"),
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

    private func input() -> HomeListInput {
        var input = HomeListInput(entries: entries(), now: now)
        input.recentCandidates = [RecentCandidate(id: "b", serverId: "s1", focusedAt: now, connected: true)]
        return input
    }

    private func newSession() -> NewSessionViewController {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "shinphony", live: 1)], tmuxSessions: ["main"])
        let model = NewSessionModel(
            probe: probe, operationId: "0123456789abcdef0123456789abcdef", nowMillis: { 1_763_250_000_000 })
        return NewSessionViewController(
            theme: .appDark, model: model, creator: FakeNewSessionCreator(), onCreated: nil, presentFolderPicker: nil)
    }

    private func capsule() -> NeedsYouCapsuleViewController {
        let vc = NeedsYouCapsuleViewController(
            theme: .appDark, watcher: NeedsYouWatcher(), seenMarker: FakeSeenMarker(),
            onOpen: nil, onOpenList: nil, hapticSink: FakeWarningHaptic(),
            announcer: FakeAnnouncer(), scheduler: FakeHoldScheduler().schedule, holdFor: 6,
            reduceMotionProvider: { true })
        vc.show(NeedsYouAnnouncement(pending: [entries()[0]]), animated: false)
        return vc
    }

    private func labels(in view: UIView) -> [String] {
        ([view] + view.allSubviews).compactMap { ($0 as? UILabel)?.text }
    }

    private func sectionTitles(_ vc: HomeListViewController) -> [String] {
        vc.snapshot.sections.compactMap(\.title)
    }

    func testHomeDashboardSwitcherAndNewSessionSwitchLiveAcrossThreeLanguages() throws {
        let home = HomeListViewController(theme: .appDark, presentation: .full)
        home.apply(input())
        let navigation = UINavigationController(rootViewController: home)
        HostRender.host(navigation, size: HostRender.Device.iPhone.size, theme: .dark)
        let dashboard = HomeListViewController(theme: .appDark, presentation: .dashboard)
        dashboard.apply(input())
        HostRender.host(UINavigationController(rootViewController: dashboard), size: CGSize(width: 1032, height: 1376),
                        theme: .dark)
        let switcher = SessionSwitcherViewController(
            theme: .appDark, sessions: [SwitcherSession(id: "a", name: "Alpha", hostName: "Mac mini")], currentID: "a")
        HostRender.host(UINavigationController(rootViewController: switcher), size: HostRender.Device.iPhone.size,
                        theme: .dark)
        let create = newSession()
        HostRender.host(UINavigationController(rootViewController: create), size: HostRender.Device.iPhone.size,
                        theme: .dark)
        let needsYou = capsule()
        HostRender.host(needsYou, size: HostRender.Device.iPhone.size, theme: .dark)

        XCTAssertEqual(home.title, "Home")
        XCTAssertEqual(Array(sectionTitles(home).prefix(2)), ["Needs You", "Continue Working"])
        XCTAssertEqual(Array(sectionTitles(dashboard).prefix(2)), ["Needs You", "Continue Working"])
        XCTAssertEqual(switcher.title, "Sessions")
        XCTAssertEqual(switcher.searchField.placeholder, "Search sessions")
        XCTAssertEqual(create.title, "New session")
        XCTAssertEqual(create.navigationItem.leftBarButtonItem?.title, "Cancel")
        XCTAssertTrue(labels(in: needsYou.view).contains { $0.hasPrefix("Fix the login redirect · Needs you") })

        let expected: [(AppLanguage, String, String, String, String, String, String, String)] = [
            (.simplifiedChinese, "首页", "待你处理", "继续工作", "会话", "搜索会话", "新建会话", "Fix the login redirect · 待你处理"),
            (.traditionalChinese, "首頁", "待你處理", "繼續工作", "工作階段", "搜尋工作階段", "新增工作階段", "Fix the login redirect · 待你處理"),
            (.english, "Home", "Needs You", "Continue Working", "Sessions", "Search sessions", "New session",
             "Fix the login redirect · Needs you"),
        ]
        for (language, title, needs, recent, sessions, search, newTitle, capsuleHeadline) in expected {
            ShinL10n.setLanguage(language, notify: false)
            for controller in [home, dashboard] { controller.applyLanguage() }
            switcher.applyLanguage()
            create.applyLanguage()
            needsYou.applyLanguage()
            let name = language.rawValue
            XCTAssertEqual(home.title, title, name)
            XCTAssertEqual(Array(sectionTitles(home).prefix(2)), [needs, recent], name)
            XCTAssertEqual(Array(sectionTitles(dashboard).prefix(2)), [needs, recent], name)
            XCTAssertEqual(switcher.title, sessions, name)
            XCTAssertEqual(switcher.searchField.placeholder, search, name)
            XCTAssertEqual(create.title, newTitle, name)
            XCTAssertEqual(create.navigationItem.leftBarButtonItem?.title, L10n.Common.cancel, name)
            XCTAssertTrue(labels(in: needsYou.view).contains { $0.hasPrefix(capsuleHeadline) },
                          "\(name): capsule \(labels(in: needsYou.view))")
        }

        for language in [AppLanguage.simplifiedChinese, .traditionalChinese] {
            ShinL10n.setLanguage(language, notify: false)
            let name = language.rawValue
            assertClean(AccessibilityAudit.matrix("home-l10n-list-\(name)", categories: [.large, .accessibilityExtraLarge]) {
                let vc = HomeListViewController(theme: .appDark)
                vc.apply(self.input())
                return vc
            })
            assertClean(AccessibilityAudit.matrix(
                "home-l10n-dashboard-\(name)", sizes: [CGSize(width: 1032, height: 1376)],
                categories: [.large, .accessibilityExtraLarge]) {
                let vc = HomeListViewController(theme: .appDark, presentation: .dashboard)
                vc.apply(self.input())
                return vc
            })
            assertClean(AccessibilityAudit.matrix("home-l10n-switcher-\(name)", categories: [.large, .accessibilityExtraLarge]) {
                SessionSwitcherViewController(
                    theme: .appDark, sessions: [SwitcherSession(id: "a", name: "Alpha", hostName: "Mac mini")],
                    currentID: "a")
            })
            assertClean(AccessibilityAudit.matrix("home-l10n-new-session-\(name)", categories: [.large, .accessibilityExtraLarge]) {
                self.newSession()
            })
            assertClean(AccessibilityAudit.matrix("home-l10n-capsule-\(name)") {
                self.capsule()
            })
        }
    }

    /// Tier A evidence (2.7): Home Cards in zh-Hans Dark, zh-Hant Light and zh-Hans at AX3 (`HOSTRENDER_OUT`).
    func testHostRendersHomeCardsInChinese() throws {
        var written = 0
        for (variant, language, theme, host, category) in L10nRenderVariants.all {
            ShinL10n.setLanguage(language, notify: false)
            let vc = HomeListViewController(theme: theme)
            vc.apply(input())
            let data = try HostRender.png(
                of: UINavigationController(rootViewController: vc), size: HostRender.Device.iPhone.size, theme: host,
                contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 5_000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "i18n-home-cards-\(variant)", to: directory)
            }
            written += 1
        }
        XCTAssertEqual(written, 3)
    }
}

/// The three PR 2 render variants (criterion 2.7).
enum L10nRenderVariants {
    static let all: [(String, AppLanguage, ShinTheme, HostRender.Theme, UIContentSizeCategory)] = [
        ("zh-Hans-dark", .simplifiedChinese, .appDark, .dark, .large),
        ("zh-Hant-light", .traditionalChinese, .appLight, .light, .large),
        ("zh-Hans-ax3", .simplifiedChinese, .appDark, .dark, .accessibilityExtraLarge),
    ]
}

private extension UIView {
    var allSubviews: [UIView] { subviews.flatMap { [$0] + $0.allSubviews } }
}
#endif
