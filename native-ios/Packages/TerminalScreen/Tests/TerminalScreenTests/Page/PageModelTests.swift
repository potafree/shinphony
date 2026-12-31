import AppCore
import Foundation
import ShinModels
import TerminalUI
import XCTest
@testable import TerminalScreen

@MainActor
final class PageModelTests: XCTestCase {
    func testAnHcSessionScrollsAsHc() {
        let config = TerminalSourceTraits(manager: .hc).viewConfiguration
        XCTAssertEqual(config.scrollSource, .hc)
        XCTAssertFalse(config.showsKeyBar)
        XCTAssertEqual(TerminalSourceTraits(manager: .tmux).viewConfiguration.scrollSource, .plain)
        XCTAssertEqual(TerminalSourceTraits(manager: nil).viewConfiguration.scrollSource, .plain)
    }

    func testOnlyAnHcSessionCoalescesWheelReportsUntilOutput() {
        XCTAssertTrue(TerminalSourceTraits(manager: .hc).viewConfiguration.coalescesWheelUntilOutput)
        for manager in RemoteSessionManager.allCases where manager != .hc {
            XCTAssertFalse(TerminalSourceTraits(manager: manager).viewConfiguration.coalescesWheelUntilOutput, manager.rawValue)
        }
        XCTAssertFalse(TerminalSourceTraits(manager: nil).viewConfiguration.coalescesWheelUntilOutput)
    }

    func testRexAnswersQueriesAndOwnsTheScreenWithoutItsSource() {
        let rex = TerminalSourceTraits(manager: .rex)
        XCTAssertTrue(rex.answersTerminalQueries)
        XCTAssertTrue(rex.ownsScreen)
        XCTAssertFalse(rex.viewConfiguration.forwardsQueryReplies)
        XCTAssertFalse(TerminalSourceTraits(manager: .tmux).ownsScreen)
    }

    func testTheBannerHasOneStatePerConnectionStatusAndRetryOnlyWhenNothingIsRunning() {
        func banner(_ status: SessionStatus, failure: SessionFailure? = nil, user: Bool = false) -> ConnectionBanner? {
            ConnectionBanner.make(for: OpenSession(id: "s", serverID: "m", title: "t", status: status, failure: failure,
                                                   userDisconnected: user))
        }
        XCTAssertNil(banner(.connected))
        XCTAssertEqual(banner(.connecting), ConnectionBanner(message: "Connecting…", tone: .progress, retryTitle: nil))
        XCTAssertEqual(banner(.reconnecting)?.retryTitle, nil)
        XCTAssertEqual(banner(.disconnected)?.retryTitle, "Retry")
        XCTAssertEqual(banner(.disconnected, user: true)?.retryTitle, "Reconnect")
        XCTAssertEqual(banner(.needsUser(.target))?.tone, .attention)
        XCTAssertEqual(banner(.failed, failure: nil),
                       ConnectionBanner(message: "Connection lost", tone: .failure, retryTitle: "Retry"))
        XCTAssertEqual(banner(.failed, failure: .targetGone)?.message, "This session ended on the computer")
    }

    /// R3a: the glass tool pill shows icons on compact width, labels on regular width; the smallest phones at
    /// accessibility sizes fold it into one menu button.
    func testToolPillStyleByWidthAndTextSize() {
        // Round 1: below 430pt the pill is one current-tool menu button, so the title keeps its room.
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: true, accessibility: false, width: 393), .menu)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: true, accessibility: false, width: 429), .menu)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: true, accessibility: false, width: 430), .icons)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: false, accessibility: false, width: 834), .labels)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: true, accessibility: false), .icons)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: true, accessibility: true), .menu)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: false, accessibility: false), .labels)
        XCTAssertEqual(ToolSwitchStyle.resolve(compactWidth: false, accessibility: true), .icons)
    }

    func testHeaderStatusWordAndTone() {
        XCTAssertEqual(TerminalHeaderStatus(.connected), TerminalHeaderStatus(word: "Connected", tone: .success))
        XCTAssertEqual(TerminalHeaderStatus(.connecting).tone, .warning)
        XCTAssertEqual(TerminalHeaderStatus(.reconnecting).word, "Reconnecting")
        XCTAssertEqual(TerminalHeaderStatus(.needsUser(.target)).tone, .warning)
        XCTAssertEqual(TerminalHeaderStatus(.failed).tone, .danger)
        XCTAssertEqual(TerminalHeaderStatus(.disconnected), TerminalHeaderStatus(word: "Disconnected", tone: .idle))
    }

    /// R3a: host · path (the space when no path is known).
    func testTheSubtitleIsHostThenPath() {
        XCTAssertEqual(TerminalPageHeader(title: "Fix", space: "shinphony", computer: "Mac mini").subtitle,
                       "Mac mini · shinphony")
        XCTAssertEqual(TerminalPageHeader(title: "Fix", space: "shinphony", computer: "Mac mini", path: "~/code").subtitle,
                       "Mac mini · ~/code")
        XCTAssertEqual(TerminalPageHeader(title: "Fix", space: nil, computer: "Mac mini").subtitle, "Mac mini")
        XCTAssertEqual(TerminalPageHeader(title: "Fix", space: "", computer: "Mac mini").subtitle, "Mac mini")
    }

    /// F1 (#751, user decision 2026-12-18): Esc · Tab · Paste · Ctrl · Alt, then the arrows and Ctrl+C.
    func testTheDefaultBarLeadsWithEscTabPasteCtrlAltThenArrowsAndCtrlC() {
        let bar = KeyBarItem.bar()
        XCTAssertEqual(Array(bar.prefix(11)), [
            .action(.escape), .action(.tab), .action(.paste), .modifier(.control), .modifier(.alt),
            .action(.attach), .action(.arrowUp), .action(.arrowDown), .action(.arrowLeft), .action(.arrowRight), .action(.ctrlC)
        ])
        XCTAssertEqual(Set(bar), Set(TerminalAccessoryAction.withRequiredDefaults(TerminalAccessoryAction.defaultActions)
            .filter { $0 != .commandModifier }.map(KeyBarItem.action) + [.modifier(.control), .modifier(.alt)]))
        XCTAssertFalse(KeyBarItem.bar(actions: [.commandModifier, .escape]).contains(.action(.commandModifier)))
        XCTAssertEqual(Set(KeyBarItem.fullSet.map(\.identifier)).count, KeyBarItem.fullSet.count)
    }

    /// F1: the bar shows the person's keys in the order they saved; no key is pulled to the front or the end.
    func testTheBarKeepsTheSavedOrderOfEveryKey() {
        func actions(_ bar: [KeyBarItem]) -> [TerminalAccessoryAction] {
            bar.compactMap { item in
                if case let .action(action) = item { return action }
                return nil
            }
        }
        let orders: [[TerminalAccessoryAction]] = [
            [.tmux, .pageUp, .pageDown, .ctrlC, .paste, .tab, .escape, .arrowRight, .arrowUp],
            [.paste, .tmux, .home, .pageDown, .escape, .pageUp, .arrowLeft, .end, .tab],
            TerminalAccessoryAction.defaultActions.reversed()
        ]
        for saved in orders {
            let bar = KeyBarItem.bar(actions: saved)
            XCTAssertEqual(actions(bar), saved)
            // Ctrl and Alt are not keys the person arranges: they keep one place, after the third key.
            XCTAssertEqual(Array(bar[3 ... 4]), [.modifier(.control), .modifier(.alt)])
        }
        XCTAssertEqual(KeyBarItem.bar(actions: [.tmux, .pageUp, .pageDown]).suffix(2), [.modifier(.control), .modifier(.alt)])
        let custom = TerminalCustomAction(id: "c1", label: "Deploy", kind: .text, text: "make deploy")
        XCTAssertEqual(KeyBarItem.bar(actions: orders[0], customActions: [custom]).last, .custom(id: "c1", label: "Deploy"))
    }
}
