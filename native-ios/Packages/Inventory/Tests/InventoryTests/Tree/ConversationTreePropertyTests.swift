import Foundation
import XCTest
@testable import Inventory
import ShinModels

final class ConversationTreePropertyTests: XCTestCase {
    private struct Lcg {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    func testGroupingHoldsForRandomHcHosts500Seeds() {
        let spaces: [(String?, String?)] = [
            ("spendflare", "sp5fe0"), ("Shinphony", "sp-shinphony"),
            ("Demo-project", "sp-demo-project"), (nil, nil),
        ]
        var failures: [String] = []
        var pinnedSeen = 0, helpersSeen = 0, pinnedHelpersSeen = 0, spacelessSeen = 0
        for seed in 0..<500 {
            var rng = Lcg(state: UInt64(seed) &+ 1)
            let count = rng.next(12)
            var targets: [RemoteSessionTarget] = []
            for i in 0..<count {
                let helperOf: RemoteSessionTarget? = !targets.isEmpty && rng.next(3) == 0
                    ? targets[rng.next(targets.count)] : nil
                let space = helperOf != nil ? (helperOf!.hcSpace, helperOf!.hcSpaceId) : spaces[rng.next(spaces.count)]
                let pinned = rng.next(4) == 0
                targets.append(RemoteSessionTarget(
                    manager: .hc, name: "t\(i)x",
                    agent: [nil, "Claude Code", "Codex", "pi"][rng.next(4)],
                    activity: [nil, "working", "done", "blocked"][rng.next(4)],
                    observedAt: Date(timeIntervalSince1970: 1763563200 + TimeInterval(rng.next(60))),
                    hcCoreId: "core-example", hcCreatedMs: 100 + i,
                    hcSocket: "/tmp/example/hc.sock", hcSession: "default",
                    hcSpace: space.0, hcSpaceId: space.1, hcPinned: pinned,
                    hcParent: helperOf?.name, displayName: "session \(i)"))
            }
            for tgt in targets {
                if tgt.hcPinned == true { pinnedSeen += 1 }
                if tgt.hcParent != nil { helpersSeen += 1 }
                if tgt.hcPinned == true && tgt.hcParent != nil { pinnedHelpersSeen += 1 }
                if tgt.hcSpaceId == nil { spacelessSeen += 1 }
            }
            let m = ConversationTree.build([
                MachineTreeInput(
                    server: ServerProfile(id: "example-host", name: "Example", host: "192.0.2.10", port: 22, username: "alex"), connected: true,
                    discovered: targets),
            ]).machines[0]
            let groups = Dictionary(uniqueKeysWithValues: m.groups.map { ($0.id, $0) })
            func idsIn(_ group: TreeGroup) -> [String] {
                group.conversations.flatMap { [$0.id] + $0.helpers.map(\.id) }
            }
            let pinnedTopIds = Set(groups["pinned"]?.conversations.map(\.id) ?? [])
            let allPinnedTreeIds = Set(groups["pinned"].map(idsIn) ?? [])
            for tgt in targets {
                let gid = "hc:\(tgt.hcSpaceId ?? tgt.hcSpace ?? "hc")"
                let inPinnedTop = pinnedTopIds.contains(tgt.identity)
                let inPinnedTree = allPinnedTreeIds.contains(tgt.identity)
                let inSpace = groups[gid].map { idsIn($0).contains(tgt.identity) } ?? false
                if (tgt.hcPinned ?? false) != inPinnedTop {
                    failures.append("seed \(seed): \(tgt.name) top-level pinned mismatch")
                }
                if inPinnedTree == inSpace {
                    failures.append("seed \(seed): \(tgt.name) must appear in exactly one of Pinned or \(gid) (inPinnedTree=\(inPinnedTree), inSpace=\(inSpace))")
                }
            }
            let acrossGroups = m.groups.flatMap(idsIn)
            if acrossGroups.count != Set(acrossGroups).count || acrossGroups.count != targets.count {
                failures.append("seed \(seed): expected \(targets.count) unique appearances across groups, got \(acrossGroups.count)")
            }
            for group in m.groups where idsIn(group).count != Set(idsIn(group)).count {
                failures.append("seed \(seed): \(group.id) lists a session twice")
            }
            let total = m.conversations.map(\.id)
            if total.count != Set(total).count {
                failures.append("seed \(seed): machine counts twice")
            }
            let topLevel = Set(m.groups.flatMap { $0.conversations.map(\.id) })
            if !topLevel.allSatisfy({ total.contains($0) }) {
                failures.append("seed \(seed): machine total misses a row")
            }
        }
        XCTAssertEqual(failures, [], failures.prefix(10).joined(separator: "\n"))
        XCTAssertGreaterThan(pinnedSeen, 200)
        XCTAssertGreaterThan(helpersSeen, 200)
        XCTAssertGreaterThan(pinnedHelpersSeen, 50)
        XCTAssertGreaterThan(spacelessSeen, 200)
    }
}
