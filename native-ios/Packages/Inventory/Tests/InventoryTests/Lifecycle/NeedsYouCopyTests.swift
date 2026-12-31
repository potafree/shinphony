import Foundation
import XCTest
@testable import Inventory

/// NR-99c round 2 (Astra, U-2): a Needs you row says its kind, a route-less row is titled with its agent, and a
/// route-less question shows its question as the note.
final class NeedsYouCopyTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_763_531_000)

    private func routeLess(agent: String?, category: String, status: String = "attention", question: String? = nil,
                           body: String? = nil) -> AgentEntry {
        let row = agentConversationFromPush(AgentPushInput(
            hostId: "mac-mini", eventId: "e1", status: status, project: "Shinsoku", questionText: question, agent: agent,
            category: category, body: body), now: t0)
        return AgentEntry(conversation: row, hostId: "mac-mini", hostName: "Mac mini")
    }

    func testARouteLessRowIsTitledWithItsAgentNeverTheComputer() {
        XCTAssertEqual(routeLess(agent: "codex", category: "approval_required").title, "Codex")
        XCTAssertEqual(routeLess(agent: "claude", category: "question", question: "Which?").title, "Claude Code")
        XCTAssertEqual(routeLess(agent: nil, category: "approval_required").title, "Agent")
        XCTAssertEqual(agentDisplayName("agy"), "Antigravity")
    }

    func testARouteLessQuestionShowsItsQuestionAsTheNote() {
        XCTAssertEqual(routeLess(agent: "codex", category: "question", question: "Which branch?").line, "Which branch?")
        XCTAssertEqual(routeLess(agent: "codex", category: "approval_required", body: "Run git push?").line, "Run git push?")
        XCTAssertNil(routeLess(agent: "codex", category: "approval_required").line, "no line to show, no session-list line")
    }

    func testANeedsYouRowSaysItsKind() {
        XCTAssertEqual(agentKindWord(.question, source: .hook), "Question")
        XCTAssertEqual(agentKindWord(.approval, source: .hook), "Approval")
        XCTAssertEqual(agentKindWord(.failed, source: .hook), "Failed")
        XCTAssertEqual(agentKindWord(.working, source: .hook), "Working")
        XCTAssertEqual(agentKindWord(.question, source: .mux, mux: "hc"), "Needs you", "hc alone cannot tell which kind")
    }
}
