import Foundation
import Inventory
import XCTest
@testable import HomeUI

final class NeedsYouCapsuleModelTests: XCTestCase {

    func testPrimaryFirstDoesNotReannounceRenameOrChangePluralAction() {
        let first = NeedsYouCapsulePresentation.make(.init(pending: [entry("a", title: "Old")]))
        let renamed = NeedsYouCapsulePresentation.make(.init(pending: [entry("a", title: "New")]))
        XCTAssertTrue(renamed.headlineText.hasPrefix("New ·"))
        XCTAssertTrue(renamed.accessibilityLabel.hasPrefix("New"))
        XCTAssertEqual(first.identityKey, renamed.identityKey)
        let plural = NeedsYouCapsulePresentation.make(.init(pending: [entry("a"), entry("b")]))
        XCTAssertTrue(plural.opensList)
        XCTAssertTrue(plural.headlineText.hasPrefix("2 agents need you"))
    }


    private static let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func entry(_ id: String, agent: String? = "claude", title: String = "fix tap routing", message: String? = "Which branch?", sinceOffset: TimeInterval = 0) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(id: id, title: title, mux: "hc", directory: "/Users/me/repos/Shinphony", agent: agent, state: .question, stateSource: .hook, since: Self.now.addingTimeInterval(sinceOffset), message: message),
            hostId: "s1", hostName: "Mac mini"
        )
    }

    func testNeedsYouAndHomeListStripHcWithoutMutatingIdentity() {
        let raw = "<hc from='t7 review' reach='later'>Which branch?</hc>"
        let item = entry("c_a", message: raw)
        let announcement = NeedsYouAnnouncement(pending: [item])
        let p = NeedsYouCapsulePresentation.make(announcement)
        XCTAssertEqual(p.messageText, "Which branch?")
        XCTAssertFalse(p.accessibilityLabel.contains("<hc"))
        XCTAssertTrue(p.identityKey.hasSuffix(announcement.spoken))
        XCTAssertEqual(announcement.newest.conversation.message, raw)
        let row = homeAgentRowData(entry: item, unread: true, now: Self.now)
        XCTAssertEqual(row.messageLine, "Which branch?")
        XCTAssertFalse(row.spokenLabel.contains("<hc"))
        XCTAssertEqual(row.id, item.id)
    }

    func testSinglePresentationMarkIsAgentMonogram() {
        let p = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_a")]))
        XCTAssertEqual(p.markText, "Cl")
        XCTAssertFalse(p.opensList)
        XCTAssertEqual(p.sessionId, "c_a")
    }

    func testMultiplePresentationMarkIsCountAndOpensList() {
        let p = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_a", sinceOffset: 60), entry("c_b", agent: "pi", sinceOffset: 0)]))
        XCTAssertEqual(p.markText, "2")
        XCTAssertTrue(p.opensList)
        XCTAssertEqual(p.headlineText, "2 agents need you · fix tap routing")
    }

    func testHeadlineCombinesAgentWordAndTitleAndMessageIsOneLine() {
        let p = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_a")]))
        XCTAssertEqual(p.headlineText, "fix tap routing · Needs you")
        XCTAssertEqual(p.messageText, "Which branch?")
    }

    func testAccessibilityLabelEqualsSpokenAndHintDiffersByTarget() {
        let single = NeedsYouAnnouncement(pending: [entry("c_a")])
        let singleP = NeedsYouCapsulePresentation.make(single)
        XCTAssertNotEqual(singleP.accessibilityLabel, single.spoken)
        XCTAssertEqual(singleP.accessibilityLabel, "fix tap routing · Needs you, Claude Code: Which branch?")
        XCTAssertTrue(singleP.accessibilityHint.lowercased().contains("open"))
        let multi = NeedsYouAnnouncement(pending: [entry("c_a", sinceOffset: 60), entry("c_b", sinceOffset: 0)])
        let multiP = NeedsYouCapsulePresentation.make(multi)
        XCTAssertEqual(multiP.accessibilityLabel, multi.spoken)
        XCTAssertTrue(multiP.accessibilityHint.lowercased().contains("list"))
    }

    func testIdentityKeySameForSameAnnouncementDifferentForNewer() {
        let a = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_a")]))
        let aAgain = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_a")]))
        let b = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_b", agent: "codex", title: "merge site", message: "Now?", sinceOffset: 30)]))
        XCTAssertEqual(a.identityKey, aAgain.identityKey)
        XCTAssertNotEqual(a.identityKey, b.identityKey)
    }

    func testReduceMotionSelectsFadeOtherwiseSpring() {
        XCTAssertEqual(NeedsYouCapsuleEntranceKind.kind(reduceMotion: true), .fade)
        XCTAssertEqual(NeedsYouCapsuleEntranceKind.kind(reduceMotion: false), .spring)
    }

    func testUnknownAgentMarkFallsBackToWordInitials() {
        let p = NeedsYouCapsulePresentation.make(NeedsYouAnnouncement(pending: [entry("c_x", agent: "something-new", title: "hello")]))
        XCTAssertEqual(p.markText, "An")
        XCTAssertEqual(p.headlineText, "hello · Needs you")
    }
}
