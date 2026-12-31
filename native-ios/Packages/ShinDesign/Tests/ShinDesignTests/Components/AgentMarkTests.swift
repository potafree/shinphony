import ShinDesign
import XCTest

final class AgentMarkTests: XCTestCase {
    func testAgentMarkKnownAgents() {
        XCTAssertEqual(ShinAgentMarkInfo.known("claude"), ShinAgentMarkInfo(monogram: "Cl", name: "Claude Code"))
        XCTAssertEqual(ShinAgentMarkInfo.known("Codex"), ShinAgentMarkInfo(monogram: "Cx", name: "Codex"))
        XCTAssertEqual(ShinAgentMarkInfo.known("agy"), ShinAgentMarkInfo(monogram: "Ag", name: "Antigravity"))
        XCTAssertEqual(ShinAgentMarkInfo.known("dsh-2"), ShinAgentMarkInfo(monogram: "ds", name: "dsh"))
        XCTAssertEqual(ShinAgentMarkInfo.known("pi"), ShinAgentMarkInfo(monogram: "π", name: "pi"))
        XCTAssertEqual(ShinAgentMarkInfo.known("my-omp"), ShinAgentMarkInfo(monogram: "om", name: "omp"))
    }

    func testAgentMarkUnknownAgentsFallback() {
        XCTAssertNil(ShinAgentMarkInfo.known(nil))
        XCTAssertNil(ShinAgentMarkInfo.known(""))
        XCTAssertNil(ShinAgentMarkInfo.known("tmux"))
        XCTAssertNil(ShinAgentMarkInfo.known("hc"))
    }
}
