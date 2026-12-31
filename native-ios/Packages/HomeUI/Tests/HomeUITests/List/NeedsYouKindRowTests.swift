import Foundation
import Inventory
import ShinDesign
import XCTest
@testable import HomeUI

/// NR-99c round 2: rows inside Needs you say their kind (the header already says Needs you), a route-less row is
/// titled with its agent and names project and computer once, and its note is the question.
final class NeedsYouKindRowTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_763_531_600)

    private func pushed(agent: String, category: String, question: String? = nil, body: String? = nil) -> AgentEntry {
        let row = agentConversationFromPush(AgentPushInput(
            hostId: "mac-mini", eventId: "e1", status: "attention", project: "Shinsoku", questionText: question,
            agent: agent, category: category, body: body), now: now.addingTimeInterval(-60))
        return AgentEntry(conversation: row, hostId: "mac-mini", hostName: "Mac mini")
    }

    func testANeedsYouRowSaysApprovalOrQuestionNotNeedsYou() {
        let approval = homeAgentRowData(entry: pushed(agent: "codex", category: "approval_required", body: "Run git push?"),
                                        unread: true, now: now)
        XCTAssertEqual(approval.stateWord, "Approval")
        let question = homeAgentRowData(entry: pushed(agent: "claude", category: "question", question: "Which branch?"),
                                        unread: true, now: now)
        XCTAssertEqual(question.stateWord, "Question")
    }

    func testARouteLessRowIsTitledWithItsAgentAndNamesTheComputerOnce() {
        let data = homeAgentRowData(entry: pushed(agent: "codex", category: "question", question: "Which branch?"),
                                    unread: true, now: now)
        XCTAssertEqual(data.title, "Codex")
        XCTAssertEqual(data.secondLine, "Question · Shinsoku · Mac mini")
        XCTAssertEqual(data.messageLine, "Which branch?")
        XCTAssertFalse(data.spokenLabel.contains("Open the session list"))
    }

    /// Inventory names agents without ShinDesign: its names are the badge's.
    func testTheAgentNamesAreTheBadgeNames() {
        for agent in ["claude", "codex", "agy", "dsh", "pi", "omp"] {
            XCTAssertEqual(agentDisplayName(agent), ShinAgentMarkInfo.known(agent)?.name, agent)
        }
    }
}
