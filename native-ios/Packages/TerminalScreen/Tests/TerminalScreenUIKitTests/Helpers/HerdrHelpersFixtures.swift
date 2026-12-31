#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
@testable import TerminalScreen

/// The production-shaped helper tree of #913 §2.2: coordinator `t2sh` with a blocked, two working, an unread done
/// (with a grandchild), a recently finished and two older finished helpers.
@MainActor
enum HerdrHelpersFixtures {
    static let nowMs = 1_766_000_000_000
    static let root = "t2sh"

    static func helper(
        _ address: String, title: String, agent: String?, activity: String? = nil, parent: String = root,
        createdAgo: Int, statusAgo: Int? = nil, message: String? = nil, directory: String? = nil,
        state: String? = nil, finishedAgo: Int? = nil, exitCode: Int? = nil, turn: Int? = nil, seenTurn: Int? = nil
    ) -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: address, directory: directory, agent: agent, activity: activity,
            hcCoreId: "core1", hcCreatedMs: nowMs - createdAgo, hcPid: 4242, hcParent: parent, hcMessage: message,
            hcState: state ?? "live", hcStatusMs: statusAgo.map { nowMs - $0 }, hcFinishedMs: finishedAgo.map { nowMs - $0 },
            hcExitCode: exitCode, hcTurn: turn, hcSeenTurn: seenTurn, hcName: title, displayName: title)
    }

    static let blocked = helper(
        "devbox/t76", title: "card-a-contracts", agent: "claude", activity: "blocked", createdAgo: 900_000,
        statusAgo: 30_000, message: "trust this folder", directory: "/var/tmp/quotr-research/v01-offline")
    static let working = helper(
        "t36k", title: "topbar-pill-909", agent: "pi", activity: "working", createdAgo: 600_000, statusAgo: 5_000,
        directory: "~/repos/Shinphony-topbar-909", turn: 0)
    static let working2 = helper(
        "t37a", title: "carbon-plan", agent: "codex", activity: "working", createdAgo: 500_000, statusAgo: 2_000,
        directory: "~/repos/carbon")
    static let done = helper(
        "devbox/t6x", title: "track-testing", agent: "claude", activity: "done", createdAgo: 800_000,
        statusAgo: 60_000, message: "Wave-2 Card SW-1 complete: 14 tests pass", directory: "~/prestancelab",
        turn: 2, seenTurn: 1)
    static let grandchild = helper(
        "devbox/t6y", title: "sub-vitest", agent: "pi", activity: "working", parent: "devbox/t6x",
        createdAgo: 300_000, directory: "~/prestancelab/web")
    static let finished = helper(
        "t3aa", title: "seed-fixtures", agent: nil, createdAgo: 1_200_000, directory: "~/repos/seed",
        state: "finished", finishedAgo: 240_000, exitCode: 0)
    static let old1 = helper(
        "t1aa", title: "old-lint", agent: nil, createdAgo: 4_000_000, state: "finished", finishedAgo: 2_700_000,
        exitCode: 0)
    static let old2 = helper(
        "t1ab", title: "old-build", agent: nil, createdAgo: 4_100_000, state: "finished", finishedAgo: 2_750_000,
        exitCode: 0)

    static var terminals: [RemoteSessionTarget] {
        [working, blocked, working2, done, grandchild, finished, old1, old2]
    }

    static var subtree: HerdrHelperSubtree {
        HerdrHelperSubtree.build(rootAddress: root, terminals: terminals, nowMs: nowMs)
    }

    static var list: HcListResult {
        HcListResult(entries: terminals.map { target in
            let status: HcStatusDetail?
            switch target.name {
            case blocked.name:
                status = HcStatusDetail(app: "claude", state: "blocked", kind: "permission", msg: "trust this folder",
                                        title: nil, progress: nil)
            case working.name:
                status = HcStatusDetail(app: "pi", state: "working", kind: nil, msg: nil, title: "Running swift test",
                                        progress: nil)
            case done.name:
                status = HcStatusDetail(app: "claude", state: "done", kind: nil, msg: done.hcMessage, title: nil,
                                        progress: nil)
            default:
                status = nil
            }
            return HcListEntry(target: target, status: status, template: nil)
        }, hiddenFinished: 18, machines: [
            HcMachineView(name: "devbox", host: "devbox", id: "3fb8a0c0", state: "connected", version: "0.1.16")
        ])
    }

    static let blockedTranscript = """
    ╭──────────────────────────────────────────────────────────────────────────────────────╮
    │ Do you trust the files in this folder?                                              │
    │                                                                                      │
    │ /var/tmp/quotr-research/v01-offline                                                  │
    │                                                                                      │
    │ ❯ 1. Yes, proceed                                                                    │
    │   2. No, exit                                                                        │
    ╰──────────────────────────────────────────────────────────────────────────────────────╯
    """

    static let workingTranscript: String = {
        var lines = ["$ swift test --package-path native-ios/Packages/TerminalScreen",
                     String(repeating: "─", count: 200)]
        for index in 1...60 {
            lines.append("Test Case 'TerminalTopBarLiquidGlassTests.test\(index)' passed (0.0\(index % 10) seconds)")
        }
        lines.append("Executed 60 tests, with 0 failures (0 unexpected) in 0.42 seconds")
        return lines.joined(separator: "\n")
    }()

    static var reads: HerdrReadCache {
        var cache = HerdrReadCache()
        cache.put(blocked.name, HcReadResult(text: blockedTranscript, complete: false, how: "screen", why: "working"))
        cache.put(working.name, HcReadResult(text: workingTranscript, complete: false, how: "stitched", why: nil))
        cache.put(done.name, HcReadResult(text: "Wave-2 Card SW-1 complete.\nAll 14 tests pass.", complete: false,
                                          how: "history", why: nil))
        cache.put(finished.name, HcReadResult(text: "Seeded 12 fixtures.\nExited (0)", complete: true, how: "history",
                                              why: nil))
        return cache
    }

    final class ManualScheduler {
        struct Pending {
            let delay: TimeInterval
            let work: @MainActor () -> Void
            let cancel: HerdrPollCancel
        }
        var pending: [Pending] = []

        func schedule(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> HerdrPollCancel {
            let cancel = HerdrPollCancel()
            pending.append(Pending(delay: delay, work: work, cancel: cancel))
            return cancel
        }

        @MainActor
        func fireAll() {
            let due = pending
            pending.removeAll()
            for item in due where !item.cancel.isCancelled { item.work() }
        }
    }

    static func controller(
        theme: ShinTheme = .appDark, initial: String? = nil, subtree: HerdrHelperSubtree = subtree,
        reads: HerdrReadCache = reads, scheduler: ManualScheduler? = nil
    ) -> HerdrHelpersViewController {
        let controller = HerdrHelpersViewController(
            theme: theme, rootAddress: root, initialSelection: initial,
            glassEnvironment: ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false,
                                                   increaseContrast: false))
        if let scheduler { controller.scheduleAfter = scheduler.schedule }
        controller.announce = { _ in }
        controller.apply(subtree: subtree, list: list, reads: reads)
        return controller
    }

    static func session(manager: RemoteSessionManager?, address: String = root, parent: String? = nil) -> OpenSession {
        let target = manager.map {
            RemoteSessionTarget(manager: $0, name: $0 == .hc ? address : "work", hcParent: parent)
        }
        return OpenSession(id: "session-\(address)", serverID: "server-1", title: "Shinphony / 2", target: target,
                           status: .connected)
    }

    static let longHeader = TerminalPageHeader(
        title: "Flutter To iOS Native Rewrite Coordinator Pane", space: "shinphony", computer: "Mac mini")

    static func badge4() -> HerdrHelpersBarMode {
        .helpers(HerdrHelpersBadge(count: 4, blocked: 1, working: 2, unreadDone: 1))
    }

    static func menuTitles(_ menu: UIMenu?) -> [String] {
        (menu?.children ?? []).flatMap { element -> [String] in
            if let sub = element as? UIMenu { return menuTitles(sub) }
            return [element.title]
        }
    }

    static func buttons(in view: UIView) -> [UIButton] {
        view.allSubviews.compactMap { $0 as? UIButton }.filter { button in
            var current: UIView? = button
            while let candidate = current, candidate !== view {
                if candidate.isHidden { return false }
                current = candidate.superview
            }
            return true
        }
    }
}
#endif
