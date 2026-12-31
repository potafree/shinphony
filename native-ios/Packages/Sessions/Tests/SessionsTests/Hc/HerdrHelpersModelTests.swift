import Foundation
import ShinModels
import XCTest
@testable import Sessions

/// #913 PR 1 criteria 2–4: wire params and parsing, the helper subtree, the transcript formatter.
final class HerdrHelpersModelTests: XCTestCase {
    // MARK: criterion 2

    func testReadParamsOmitCallerAndParseStatusKindMsgAndReadResult() throws {
        let params = try HcProvider.readParams(address: "devbox/t76", lines: 160)
        XCTAssertNil(params["caller"], "a human peek must never consume the parent's news (M-HC-CALLER)")
        XCTAssertEqual(Set(params.keys), ["terminal", "lines"])
        XCTAssertEqual(params["terminal"] as? String, "devbox/t76")
        XCTAssertEqual(params["lines"] as? Int, 160)
        XCTAssertEqual(try HcProvider.readParams(address: "t2sh")["lines"] as? Int, 160)
        XCTAssertNoThrow(try HcProvider.readParams(address: "t2sh", lines: 2000))
        XCTAssertThrowsError(try HcProvider.readParams(address: "t2sh", lines: 2001))
        XCTAssertThrowsError(try HcProvider.readParams(address: "t2sh", lines: -1))
        let wire = try JSONSerialization.data(withJSONObject: params)
        XCTAssertFalse(String(decoding: wire, as: UTF8.self).contains("caller"))
        XCTAssertEqual(HcProvider.listParams() as NSDictionary, ["all": true] as NSDictionary)

        let list: [String: Any] = [
            "hidden_finished": 18,
            "machines": [["name": "devbox", "host": "devbox", "id": "3fb8a0c0", "state": "connected",
                          "version": "0.1.16"]],
            "terminals": [
                ["address": "devbox/t76", "state": "live", "created_ms": 1_700_000_000_000, "parent": "t2sh",
                 "template": "claude",
                 "status": ["app": "claude-code", "state": "blocked", "kind": "permission",
                            "msg": "trust this folder", "title": "Claude Code", "progress": 40]],
                ["address": "t2sh", "state": "live", "created_ms": 1_699_000_000_000],
                ["address": "bad/../t1", "state": "live", "created_ms": 1],
            ],
        ]
        let parsed = HcProvider.parseListResult(list, coreId: "mac-core", windows: false)
        XCTAssertEqual(parsed.hiddenFinished, 18)
        XCTAssertEqual(parsed.machines, [HcMachineView(name: "devbox", host: "devbox", id: "3fb8a0c0",
                                                       state: "connected", version: "0.1.16")])
        XCTAssertEqual(parsed.entries.map(\.target.name), ["devbox/t76", "t2sh"])
        let blocked = try XCTUnwrap(parsed.entries.first)
        XCTAssertEqual(blocked.status, HcStatusDetail(app: "Claude Code", state: "blocked", kind: "permission",
                                                      msg: "trust this folder", title: "Claude Code", progress: 40))
        XCTAssertEqual(blocked.template, "claude")
        XCTAssertEqual(blocked.target.activity, "blocked")
        XCTAssertEqual(blocked.target.hcParent, "t2sh")
        XCTAssertEqual(blocked.target.hcMachinePrefix, "devbox")
        XCTAssertNil(parsed.entries.last?.status)
        // Unknown kinds and control characters never reach the UI.
        let odd = HcProvider.parseStatusDetail(["state": "warp", "kind": "x\u{1b}[31m", "msg": "a\nb", "progress": 400])
        XCTAssertNil(odd?.state)
        XCTAssertNil(odd?.kind)
        XCTAssertEqual(odd?.msg, "a b")
        XCTAssertNil(odd?.progress)

        let read = try XCTUnwrap(HcProvider.parseReadResult(
            ["text": "line 1\nline 2\n", "complete": true, "how": "stitched", "why": NSNull()]))
        XCTAssertEqual(read, HcReadResult(text: "line 1\nline 2\n", complete: true, how: "stitched", why: nil))
        let screen = try XCTUnwrap(HcProvider.parseReadResult(
            ["text": "", "complete": false, "how": "screen", "why": "working"]))
        XCTAssertEqual(screen.how, "screen")
        XCTAssertEqual(screen.why, "working")
        XCTAssertTrue(screen.isLiveScreenOnly)
        XCTAssertNil(HcProvider.parseReadResult(["complete": true]))
        XCTAssertNil(HcProvider.parseReadResult(["text": 3, "complete": true]))
        XCTAssertNil(HcProvider.parseReadResult(
            ["text": String(repeating: "x", count: HcProvider.maxResponseBytes + 1), "complete": true]))
    }

    // MARK: criterion 3

    static let nowMs = 1_800_000_000_000
    static let minute = 60_000

    private func t(
        _ address: String, parent: String?, activity: String? = nil, finishedAgo: Int? = nil, exit: Int? = 0,
        created: Int, statusMs: Int? = nil, turn: Int? = nil, seen: Int? = nil
    ) -> RemoteSessionTarget {
        let finished = finishedAgo != nil
        return RemoteSessionTarget(
            manager: .hc, name: address, activity: finished ? nil : activity,
            hcCoreId: "mac-core", hcCreatedMs: created, hcPid: 100,
            hcParent: parent, hcState: finished ? "finished" : "live", hcStatusMs: statusMs,
            hcFinishedMs: finishedAgo.map { Self.nowMs - $0 * Self.minute },
            hcExitCode: finished ? exit : nil, hcTurn: turn, hcSeenTurn: seen)
    }

    func testSubtreeBuildsThreeHopLineageCanonicalSortAndFoldsOlderFinished() {
        let base = Self.nowMs - 120 * Self.minute
        let eight = [
            t("t10", parent: "t2sh", activity: "working", created: base + 100, statusMs: Self.nowMs - 1_000),
            t("t11", parent: "t2sh", activity: "working", created: base + 50, statusMs: Self.nowMs - 90_000),
            t("devbox/t76", parent: "t2sh", activity: "blocked", created: base + 300, statusMs: Self.nowMs - 5_000),
            t("t13", parent: "t2sh", activity: "done", created: base + 10, turn: 2, seen: 1),
            t("t14", parent: "t10", activity: "working", created: base + 5),
            t("t15", parent: "t2sh", finishedAgo: 4, created: base + 1),
            t("t16", parent: "t2sh", finishedAgo: 45, created: base + 2),
            t("t17", parent: "t2sh", finishedAgo: 45, created: base + 3),
        ]
        let others = [
            // The root's own parent link points back into its subtree: the cycle guard stops there.
            t("t2sh", parent: "t14", activity: "working", created: base),
            t("t99", parent: nil, activity: "working", created: base),
            t("t98", parent: "t99", activity: "blocked", created: base),
            t("t97", parent: "t97", activity: "blocked", created: base),
        ]
        let tree = HerdrHelperSubtree.build(rootAddress: "t2sh", terminals: others + eight, nowMs: Self.nowMs)
        XCTAssertEqual(tree.visible.map(\.address), ["devbox/t76", "t13", "t11", "t10", "t14", "t15"])
        XCTAssertEqual(tree.visible.map(\.depth), [1, 1, 1, 1, 2, 1])
        XCTAssertEqual(tree.visible[4].parentAddress, "t10")
        XCTAssertEqual(tree.visible[4].lineage, "↳")
        XCTAssertEqual(tree.visible[0].lineage, "")
        XCTAssertEqual(tree.olderFinished.map(\.address), ["t16", "t17"])
        XCTAssertEqual(tree.olderFinishedCount, 2)
        XCTAssertTrue(tree.badgeVisible)
        XCTAssertEqual(tree.badgeCount, 6)
        XCTAssertEqual(tree.attentionCount, 1)
        XCTAssertEqual(tree.visible.first?.rank, .blocked)

        // Order is stable while workers stream: newer status on t10 never moves it ahead of t11.
        var streamed = eight
        streamed[1].hcStatusMs = Self.nowMs
        streamed[0].hcStatusMs = Self.nowMs - 400_000
        XCTAssertEqual(
            HerdrHelperSubtree.build(rootAddress: "t2sh", terminals: streamed, nowMs: Self.nowMs).visible.map(\.address),
            ["devbox/t76", "t13", "t11", "t10", "t14", "t15"])

        // Only clean helpers finished > 15 min ago: no badge (OD-1); a failure stays visible for 60 min.
        let quiet = HerdrHelperSubtree.build(rootAddress: "t2sh", terminals: Array(eight[6...]), nowMs: Self.nowMs)
        XCTAssertTrue(quiet.visible.isEmpty)
        XCTAssertFalse(quiet.badgeVisible)
        XCTAssertEqual(quiet.badgeCount, 0)
        XCTAssertEqual(quiet.olderFinishedCount, 2)
        let failed = [
            t("t20", parent: "t2sh", finishedAgo: 45, exit: 1, created: base),
            t("t21", parent: "t2sh", finishedAgo: 61, exit: 2, created: base),
            t("t22", parent: "t2sh", finishedAgo: 16, exit: 0, created: base),
            t("t23", parent: "t2sh", activity: "idle", created: base + 9),
            t("t24", parent: "t2sh", activity: "error", created: base + 9),
        ]
        let mixed = HerdrHelperSubtree.build(rootAddress: "t2sh", terminals: failed, nowMs: Self.nowMs)
        XCTAssertEqual(mixed.visible.map(\.address), ["t24", "t20", "t23"])
        XCTAssertEqual(mixed.olderFinished.map(\.address), ["t22", "t21"])

        // Depth cap: three hops below the root, never four.
        let deep = [
            t("t30", parent: "t2sh", activity: "working", created: base),
            t("t31", parent: "t30", activity: "working", created: base),
            t("t32", parent: "t31", activity: "working", created: base),
            t("t33", parent: "t32", activity: "working", created: base),
        ]
        let capped = HerdrHelperSubtree.build(rootAddress: "t2sh", terminals: deep, nowMs: Self.nowMs)
        XCTAssertEqual(capped.visible.map(\.address), ["t30", "t31", "t32"])
        XCTAssertEqual(capped.visible.map(\.depth), [1, 2, 3])
        // A mid-tier child as the root sees only its own children.
        XCTAssertEqual(
            HerdrHelperSubtree.build(rootAddress: "t31", terminals: deep, nowMs: Self.nowMs).visible.map(\.address),
            ["t32", "t33"])
        XCTAssertTrue(HerdrHelperSubtree.build(rootAddress: "t2sh", terminals: [], nowMs: Self.nowMs).visible.isEmpty)
    }

    // MARK: criterion 4

    func testTranscriptFormatterClamps200ColHorizontalDividersWithoutAlteringCodeLines() {
        let rule = String(repeating: "─", count: 200)
        let heavy = String(repeating: "━", count: 120)
        let double = String(repeating: "═", count: 16)
        let boxed = "╭" + String(repeating: "─", count: 198) + "╮"
        let titled = "── Plan " + String(repeating: "─", count: 180)
        let short = String(repeating: "─", count: 15)
        let code = "    let x = a - b  // ---------------------------- not a box rule"
        let cjk = "中文宽字符测试 日本語 한국어 ✓"
        let table = "│ a │ b │"
        let input = [rule, "plain text", heavy, double, boxed, titled, short, code, cjk, table, ""].joined(separator: "\n")
        let out = HerdrTranscriptFormatter.format(input, maxRuleColumns: 48).components(separatedBy: "\n")
        XCTAssertEqual(out.count, 11)
        XCTAssertEqual(out[0], String(repeating: "─", count: 48))
        XCTAssertEqual(out[1], "plain text")
        XCTAssertEqual(out[2], String(repeating: "━", count: 48))
        XCTAssertEqual(out[3], double, "a 16-char rule already fits in 48 columns")
        XCTAssertEqual(out[4], "╭" + String(repeating: "─", count: 46) + "╮")
        XCTAssertEqual(out[4].count, 48)
        XCTAssertEqual(out[5], "── Plan " + String(repeating: "─", count: 40))
        XCTAssertEqual(out[5].count, 48)
        XCTAssertEqual(out[6], short)
        XCTAssertEqual(out[7], code)
        XCTAssertEqual(out[8], cjk)
        XCTAssertEqual(out[9], table)
        XCTAssertEqual(out[10], "")
        // Narrow width: never below the 16-char run threshold, never alters the unchanged lines.
        let narrow = HerdrTranscriptFormatter.format(rule + "\n" + code, maxRuleColumns: 4).components(separatedBy: "\n")
        XCTAssertEqual(narrow[0], String(repeating: "─", count: 16))
        XCTAssertEqual(narrow[1], code)
        XCTAssertEqual(HerdrTranscriptFormatter.format("a\r\nb", maxRuleColumns: 48), "a\r\nb")
        XCTAssertEqual(HerdrTranscriptFormatter.format(cjk, maxRuleColumns: 48), cjk)
    }
}
