import Foundation
import ShinModels
import XCTest

final class SessionDisplayTitleTests: XCTestCase {
    private func hc(_ name: String = "peer/t1", alias: String? = nil, task: String? = nil,
                    space: String? = nil, folder: String? = nil, agent: String? = "Claude Code") -> RemoteSessionTarget {
        .init(manager: .hc, name: name, directory: folder, agent: agent, hcCoreId: "core",
              hcCreatedMs: 1, hcSpace: space, hcTitle: task, hcName: alias)
    }

    func testLiteralManualAndExplicitHCNamesAlwaysWin() {
        for literal in ["Claude Code — Shinphony", "Pi", "agy-carbon", "codex-astra", "中文", "اسم. مهمة"] {
            XCTAssertEqual(SessionDisplayTitle.resolve(openTitle: literal, hasCustomTitle: true,
                                                       target: hc(alias: "remote")).primary, literal)
            XCTAssertEqual(SessionDisplayTitle.resolve(target: hc(alias: literal)).primary, literal)
        }
    }

    func testHerdrTitleIgnoresGeneratedAgentTaskAndFallsBackToSpaceFolderAddress() {
        XCTAssertEqual(SessionDisplayTitle.resolve(target: hc(task: "✳ Claude Code — 修复·登录", space: "Shinphony", folder: "/work/Shinphony")).primary, "Shinphony")
        XCTAssertEqual(SessionDisplayTitle.resolve(target: hc(task: "Antigravity — Windows plan", space: nil, folder: "/work/اسم. مهمة")).primary, "اسم. مهمة")
        XCTAssertEqual(SessionDisplayTitle.resolve(target: hc(task: "Codex — Refactor", space: nil, folder: nil)).primary, "peer/t1")
        XCTAssertEqual(SessionDisplayTitle.resolve(target: hc(agent: "π")).harness, "Pi")
        XCTAssertEqual(SessionDisplayTitle.resolve(target: hc(agent: "agy")).harness, "Antigravity")
    }

    func testPersistedTabWithFalseCustomTitleDropsOldGeneratedOpenTitleAndDisplayName() {
        let target = RemoteSessionTarget(
            manager: .hc, name: "t3g1", directory: "/repos/Shinphony", hcCoreId: "core", hcCreatedMs: 1,
            hcSpace: "Shinphony", hcTitle: "AGY — New Auto Title", displayName: "Codex — Old Auto Title"
        )
        let resolved = SessionDisplayTitle.resolve(openTitle: "Codex — Old Auto Title", hasCustomTitle: false, target: target)
        XCTAssertEqual(resolved.primary, "Shinphony")
    }

    func testMultipleUnnamedTabsInSameSpaceDisambiguateByAddressWhenSameHarness() {
        let t1 = SessionDisplayTitle.resolve(target: hc("t1", task: "Codex — Task A", space: "Shinphony", agent: "codex"))
        let t2 = SessionDisplayTitle.resolve(target: hc("t2", task: "Codex — Task B", space: "Shinphony", agent: "codex"))
        XCTAssertEqual(t1.primary, "Shinphony")
        XCTAssertEqual(t2.primary, "Shinphony")
        let result = SessionDisplayTitle.disambiguate([
            .init(id: "a", title: t1, host: "Mac mini", address: "t1"),
            .init(id: "b", title: t2, host: "Mac mini", address: "t2"),
        ])
        XCTAssertEqual(result["a"]?.metadata, ["Codex", "t1"])
        XCTAssertEqual(result["b"]?.metadata, ["Codex", "t2"])
    }

    func testExplicitHcNameWinsVerbatimEvenWhenMatchingAgentOrContainingSeparators() {
        for name in ["Claude Code — Shinphony", "Pi", "agy-carbon", "codex-astra", "中文"] {
            let target = hc(alias: name, task: "Codex — Auto", space: "Shinphony", folder: "/repos/Shinphony")
            XCTAssertEqual(SessionDisplayTitle.resolve(target: target).primary, name)
        }
    }

    func testLegacyAmbiguousLiteralIsPreserved() {
        XCTAssertEqual(SessionDisplayTitle.resolve(openTitle: "Claude Code — Shinphony", hasCustomTitle: nil,
                                                   target: hc(alias: "New")).primary, "Claude Code — Shinphony")
    }

    func testTmuxRexAndNumberedShellKeepTheirLabels() {
        XCTAssertEqual(SessionDisplayTitle.resolve(target: .init(manager: .tmux, name: "build — logs")).primary, "build — logs")
        XCTAssertEqual(SessionDisplayTitle.resolve(target: .init(manager: .rex, name: "block", displayName: "Session · Block")).primary, "Session · Block")
        XCTAssertEqual(SessionDisplayTitle.resolve(openTitle: "Server #2", hasCustomTitle: false, target: nil).primary, "Server #2")
    }

    func testCollisionMetadataStableAcrossFiltering() {
        let siblings = [
            SessionDisplayTitle.Sibling(id: "a", title: .init(primary: "Project", harness: "Codex"), host: "Studio", address: "t1"),
            SessionDisplayTitle.Sibling(id: "b", title: .init(primary: "Project", harness: "Codex"), host: "Studio", address: "t2"),
            SessionDisplayTitle.Sibling(id: "c", title: .init(primary: "Project", harness: "Pi"), host: "Studio", address: "t3")
        ]
        let result = SessionDisplayTitle.disambiguate(siblings)
        XCTAssertEqual(result, SessionDisplayTitle.disambiguate(Array(siblings.reversed())))
        XCTAssertEqual(result["a"]?.disambiguator, "t1")
        XCTAssertEqual(result["b"]?.disambiguator, "t2")
        XCTAssertNil(result["c"]?.disambiguator)
    }
}
