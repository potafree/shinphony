import Foundation
import XCTest
@testable import Inventory

final class InventoryParseTests: XCTestCase {
    static var repoRoot: URL {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/inventory").path) {
                return url
            }
        }
        return url
    }

    private func fixture(_ name: String) -> String {
        let path = Self.repoRoot.appendingPathComponent("fixtures/inventory/\(name)").path
        return try! String(contentsOfFile: path, encoding: .utf8)
    }

    private func parseFixture(_ name: String) -> AgentInventory {
        let inv = AgentInventory.parseOutput(fixture(name), hostId: "mac-mini")
        XCTAssertNotNil(inv, name)
        return inv!
    }

    private func at(_ seconds: Int) -> Date {
        Date(timeIntervalSince1970: TimeInterval(seconds))
    }

    func testAllStatesEveryStateItsSourceAndItsWord() {
        let inventory = parseFixture("all-states.json")
        XCTAssertEqual(inventory.hostId, "mac-mini")
        XCTAssertEqual(inventory.generatedAt, at(1763250000))
        XCTAssertTrue(inventory.errors.isEmpty)
        XCTAssertEqual(inventory.conversations.count, 14)
        let byTitle = Dictionary(uniqueKeysWithValues: inventory.conversations.map { ($0.title, $0) })

        let tmp = byTitle["tmp"]!
        XCTAssertTrue(tmp.isShell)
        XCTAssertEqual(tmp.state, .idle)
        XCTAssertEqual(tmp.stateSource, .none)
        XCTAssertEqual(tmp.stateWord, "")

        let blocked = byTitle["herdr-blocked"]!
        XCTAssertEqual(blocked.state, .question)
        XCTAssertEqual(blocked.stateSource, .mux)
        XCTAssertEqual(blocked.stateWord, "Needs you")
        XCTAssertTrue(blocked.needsYou)
        XCTAssertTrue(blocked.asksForUser)

        XCTAssertEqual(byTitle["herdr-done"]!.stateWord, "Done")
        XCTAssertEqual(byTitle["herdr-error"]!.state, .failed)
        XCTAssertEqual(byTitle["herdr-error"]!.stateWord, "Failed")
        XCTAssertEqual(byTitle["agy-scan"]!.stateWord, "Working")
        XCTAssertEqual(byTitle["agy-scan"]!.agent, "agy")
        XCTAssertEqual(byTitle["codex-old"]!.stateWord, "Done")
        XCTAssertEqual(byTitle["claude-main"]!.stateWord, "Needs you")
        XCTAssertEqual(byTitle["codex-helper"]!.state, .approval)
        XCTAssertEqual(byTitle["codex-helper"]!.parent, byTitle["claude-main"]!.id)
        XCTAssertFalse(byTitle["codex-helper"]!.message?.isEmpty ?? true)
        XCTAssertFalse(byTitle["codex-nostatus"]!.isShell)
        XCTAssertEqual(byTitle["codex-nostatus"]!.stateSource, .none)
        XCTAssertEqual(byTitle["codex-nostatus"]!.stateWord, "")
        XCTAssertEqual(byTitle["codex-pane"]!.stateWord, "Active")
        XCTAssertTrue(byTitle["editor"]!.isShell)
        XCTAssertEqual(byTitle["editor"]!.stateWord, "")
        XCTAssertTrue(byTitle["logs"]!.isShell)
        XCTAssertEqual(byTitle["pi-helper"]!.stateSource, .mux)
        XCTAssertEqual(byTitle["pi-helper"]!.stateWord, "Idle")
    }

    func testEachMuxAllParse() {
        let inventory = parseFixture("each-mux.json")
        XCTAssertEqual(Set(inventory.conversations.map(\.mux)), ["hc", "tmux", "zellij", "shell"])
        let tmux = inventory.conversations.first { $0.title == "editor" }!
        XCTAssertEqual(tmux.session, "work")
        XCTAssertEqual(tmux.window, "editor")
        XCTAssertEqual(tmux.group?.kind, "tmuxSession")
        XCTAssertEqual(tmux.group?.name, "work")
        XCTAssertNil(tmux.route)
        XCTAssertTrue(tmux.matchesTarget(multiplexer: "tmux", name: "work", title: "editor"))
        XCTAssertFalse(tmux.matchesTarget(multiplexer: "tmux", name: "work", title: "logs"))
        XCTAssertFalse(tmux.matchesTarget(multiplexer: "hc", name: "work", title: nil))
        let hc = inventory.conversations.first { $0.mux == "hc" }!
        XCTAssertTrue(hc.matchesTarget(multiplexer: "hc", name: hc.window, title: nil))
        XCTAssertFalse(hc.matchesTarget(multiplexer: "hc", name: "t999", title: nil))
    }

    func testHcHelpersParentLinksChain() {
        let inventory = parseFixture("hc-helpers.json")
        let byTitle = Dictionary(uniqueKeysWithValues: inventory.conversations.map { ($0.title, $0) })
        XCTAssertEqual(byTitle["codex-helper"]!.parent, byTitle["claude-main"]!.id)
        XCTAssertEqual(byTitle["pi-helper"]!.parent, byTitle["codex-helper"]!.id)
        XCTAssertNil(byTitle["orphan"]!.parent)
    }

    func testErrorsCodesOnlyAndNoRows() {
        let inventory = parseFixture("errors.json")
        XCTAssertTrue(inventory.conversations.isEmpty)
        XCTAssertEqual(inventory.errors, ["hc_unavailable", "tmux_unavailable"])
    }

    func testTruncation200Conversations() {
        let inventory = parseFixture("truncation.json")
        XCTAssertEqual(inventory.conversations.count, 200)
        let ids = Set(inventory.conversations.map(\.id))
        XCTAssertEqual(ids.count, 200)
        for row in inventory.conversations where row.parent != nil {
            XCTAssertTrue(ids.contains(row.parent!))
        }
    }

    func testHookFixturesFeedStoreForTheirHost() {
        let store = AgentInventoryStore(clock: { Date(timeIntervalSince1970: 1763250000) })
        for name in ["all-states.json", "each-mux.json", "hc-helpers.json", "errors.json", "truncation.json"] {
            let inv = AgentInventory.parseOutput(fixture(name), hostId: "mac-mini")!
            store.setLive("mac-mini", inv)
            XCTAssertEqual(store.liveFor("mac-mini")?.hostId, "mac-mini")
            XCTAssertEqual(store.liveFor("mac-mini")?.conversations.count, inv.conversations.count)
        }
    }

    func testUnknownFieldsAndWordsDegrade() {
        let json = #"{"schema":1,"generatedAt":1763250000,"host":"","futureField":{"nested":true},"errors":["hc_unavailable","Not A Code",42],"conversations":[{"id":"c_new","title":"kept","mux":"future-mux","state":"daydreaming","stateSource":"psychic","message":"still readable","extra":5},{"id":"ignored because the title is not text","title":42}]}"#
        let inventory = AgentInventory.parseOutput(json, hostId: "h")
        XCTAssertNotNil(inventory)
        XCTAssertEqual(inventory!.conversations.count, 2)
        XCTAssertEqual(inventory!.errors, ["hc_unavailable"])
        XCTAssertEqual(inventory!.conversations[0].mux, "shell")
        XCTAssertEqual(inventory!.conversations[0].state, .unknown)
        XCTAssertEqual(inventory!.conversations[0].stateSource, .none)
        XCTAssertEqual(inventory!.conversations[0].stateWord, "")
    }

    func testRefusesBlobThatIsNotInventoryV1() {
        XCTAssertNil(AgentInventory.parseOutput(#"{"schema":2}"#, hostId: "h"))
        XCTAssertNil(AgentInventory.parseOutput(#"{"schema":1}"#, hostId: "h"))
        XCTAssertNil(AgentInventory.parseOutput(#"{"schema":1,"generatedAt":1}"#, hostId: "h"))
        XCTAssertNil(AgentInventory.parseOutput("{}", hostId: "h"))
        XCTAssertNil(AgentInventory.parseOutput("", hostId: "h"))
    }

    func testAppliesAppSideLimits() {
        let rows = (0..<260).map { "{\"id\":\"c_\($0)\",\"title\":\"row \($0)\",\"message\":\"\(String(repeating: "m", count: 400))\"}" }
        let json = "{\"schema\":1,\"generatedAt\":1763250000,\"conversations\":[\(rows.joined(separator: ","))]}"
        let inventory = AgentInventory.parseOutput(json, hostId: "h")!
        XCTAssertEqual(inventory.conversations.count, 200)
        XCTAssertEqual(inventory.conversations[0].message?.count, AgentInventoryLimits.maxMessageChars)
    }

    func testCutMessageEndsInEllipsis() {
        let msg = String(repeating: "m", count: 400)
        let json = "{\"schema\":1,\"generatedAt\":1763250000,\"conversations\":[{\"id\":\"c_1\",\"title\":\"ask\",\"message\":\"\(msg)\"}]}"
        let inventory = AgentInventory.parseOutput(json, hostId: "h")!
        let message = inventory.conversations[0].message!
        XCTAssertEqual(message.count, AgentInventoryLimits.maxMessageChars)
        XCTAssertTrue(message.hasSuffix("…"))
    }

    func testDropsControlAndBidiFromLabels() {
        let json = "{\"schema\":1,\"generatedAt\":1763250000,\"conversations\":[{\"id\":\"c_1\",\"title\":\"ok\\u202etitle\"},{\"id\":\"c_2\",\"title\":\"plain\",\"message\":\"bell\\u0007\"}]}"
        let inventory = AgentInventory.parseOutput(json, hostId: "h")!
        XCTAssertEqual(inventory.conversations[0].title, "Shell")
        XCTAssertNil(inventory.conversations[0].message)
        XCTAssertEqual(inventory.conversations[1].title, "plain")
        XCTAssertNil(inventory.conversations[1].message)
    }

    func testParseOutputFindsBlobAroundMarker() {
        let raw = "__SHINPHONY_INVENTORY_V1__\n\(fixture("all-states.json"))\n"
        XCTAssertEqual(AgentInventory.parseOutput(raw, hostId: "h")?.conversations.count, 14)
        XCTAssertNil(AgentInventory.parseOutput("", hostId: "h"))
        XCTAssertNil(AgentInventory.parseOutput("shinphony-hook: unknown command inventory", hostId: "h"))
        XCTAssertNil(AgentInventory.parseOutput(#"{"schema":1,"#, hostId: "h"))
    }

    func testCommandAddressesHookByHash() {
        XCTAssertEqual(AgentInventoryCommand.command(hookBinary: nil), "true")
        XCTAssertEqual(AgentInventoryCommand.command(hookBinary: "not-a-hash"), "true")
        let hash = String(repeating: "a", count: 64)
        let command = AgentInventoryCommand.command(hookBinary: hash)
        XCTAssertTrue(command.contains("inventory"))
        XCTAssertTrue(command.contains("shinphony-hook-\(hash)"))
    }

    func testHerdrRepeatsOwnWordsTmuxKeepsActiveQuiet() {
        func word(_ state: AgentState, _ source: AgentStateSource, _ mux: String) -> String {
            agentStateWord(state, source: source, mux: mux)
        }
        XCTAssertEqual(word(.working, .mux, "hc"), "Working")
        XCTAssertEqual(word(.done, .mux, "hc"), "Done")
        XCTAssertEqual(word(.question, .mux, "hc"), "Needs you")
        XCTAssertEqual(word(.approval, .mux, "hc"), "Needs you")
        XCTAssertEqual(word(.failed, .mux, "hc"), "Failed")
        XCTAssertEqual(word(.idle, .mux, "hc"), "Idle")
        XCTAssertEqual(word(.unknown, .mux, "hc"), "Idle")
        XCTAssertEqual(word(.working, .mux, "tmux"), "Active")
        XCTAssertEqual(word(.done, .mux, "tmux"), "Quiet")
        XCTAssertEqual(word(.question, .mux, "tmux"), "Quiet")
        XCTAssertEqual(word(.working, .none, "hc"), "")
        XCTAssertEqual(word(.failed, .hook, "hc"), "Failed")
        XCTAssertEqual(word(.question, .hook, "tmux"), "Needs you")
        XCTAssertEqual(word(.done, .hook, "tmux"), "Done")
        XCTAssertEqual(word(.unknown, .hook, "tmux"), "")
    }

    func testKindLabelsShellAndDesignRule() {
        func row(_ kind: String?, _ agent: String?, _ source: AgentStateSource) -> AgentConversation {
            AgentConversation(id: "c", title: "t", agent: agent, kind: kind, stateSource: source)
        }
        XCTAssertTrue(row("shell", "claude", .hook).isShell)
        XCTAssertFalse(row("agent", nil, .mux).isShell)
        XCTAssertTrue(row(nil, nil, .mux).isShell)
        XCTAssertFalse(row(nil, "claude", .mux).isShell)
        XCTAssertFalse(row(nil, nil, .hook).isShell)
    }

    func testStatusMapsToStateWordRowShows() {
        let done = AgentConversation(id: "c", title: "t", state: .done, stateSource: .hook)
        XCTAssertEqual(done.stateWord, "Done")
        let failed = AgentConversation(id: "c", title: "t", state: .failed, stateSource: .hook)
        XCTAssertEqual(failed.stateWord, "Failed")
        let idle = AgentConversation(id: "c", title: "t", state: .idle, stateSource: .hook)
        XCTAssertEqual(idle.stateWord, "Idle")
    }

    func testReleaseBelowInventoryJoinAsksForUpdate() {
        let below: [String: Any] = ["releaseSequence": 2026111601]
        let atMin: [String: Any] = ["releaseSequence": agentInventoryMinimumSequence]
        let zero: [String: Any] = ["releaseSequence": 0]
        XCTAssertTrue(agentHookNeedsUpdate(below))
        XCTAssertFalse(agentHookNeedsUpdate(atMin))
        XCTAssertFalse(agentHookNeedsUpdate(zero))
        XCTAssertFalse(agentHookNeedsUpdate(nil))
        XCTAssertFalse(agentHookNeedsUpdate(["releaseSequence": "x"]))
    }

    func testUpdateCommandCarriesMinimumSequence() {
        let hash = String(repeating: "b", count: 64)
        let cmd = try! AgentInventoryCommand.updateCommand(hookBinary: hash)
        XCTAssertTrue(cmd.contains("check-update --min-sequence \(agentInventoryMinimumSequence)"))
        XCTAssertTrue(cmd.contains("shinphony-hook-\(hash)"))
        XCTAssertThrowsError(try AgentInventoryCommand.updateCommand(hookBinary: "not-a-hash")) { error in
            XCTAssertEqual(error as? InventoryCommandError, .invalidHookIdentity)
        }
    }

    func testAllSixFixtureFilesParse() {
        for name in ["all-states.json", "each-mux.json", "hc-helpers.json", "errors.json", "truncation.json"] {
            XCTAssertNotNil(AgentInventory.parseOutput(fixture(name), hostId: "h"), name)
        }
        XCTAssertNotNil(fixture("README.md"))
    }
}
