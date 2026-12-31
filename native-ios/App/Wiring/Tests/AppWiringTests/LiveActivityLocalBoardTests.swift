import Foundation
import Inventory
import ShinModels
import ShinShared
import XCTest
@testable import AppWiring

final class LiveActivityLocalBoardTests: XCTestCase {
    private func host(
        _ id: String,
        name: String? = nil,
        working: Int = 0,
        needsYou: Int = 0,
        failed: Int = 0
    ) -> WidgetPulseSnapshot.HostSummary {
        .init(hostId: id, name: name ?? id, working: working, needsYou: needsYou, failed: failed)
    }

    private func item(
        _ id: String,
        hostId: String = "studio",
        status: String,
        agent: String? = "claude",
        title: String? = nil,
        project: String? = "Shinphony",
        updatedAt: Int = 1_000
    ) -> WidgetPulseSnapshot.PulseItem {
        .init(
            id: id,
            hostId: hostId,
            status: status,
            agent: agent,
            title: title ?? id,
            project: project,
            updatedAt: updatedAt
        )
    }

    func testSingleActiveSessionPopulatesRichTitleAndCountsInsteadOfWaiting() {
        let pulse = WidgetPulseSnapshot(
            updatedAt: 2_000,
            privateMode: false,
            totalWorking: 1,
            hosts: [host("studio", name: "Mac Studio", working: 1)],
            items: [
                item("sess-1", hostId: "studio", status: "working", agent: "codex",
                     title: "Refactor auth middleware", project: "backend", updatedAt: 1_995)
            ]
        )

        let board = LiveActivityLocalBoard.build(forHostId: "studio", from: pulse)

        XCTAssertEqual(board.status, "working")
        XCTAssertEqual(board.title, "Refactor auth middleware")
        XCTAssertEqual(board.agent, "codex")
        XCTAssertEqual(board.project, "backend")
        XCTAssertEqual(board.updatedAt, 2_000)
        XCTAssertEqual(board.counts, .init(working: 1, attention: 0, failed: 0, completed: 0))
        XCTAssertEqual(board.totalCount, 1)
        XCTAssertEqual(board.items.count, 1)
        XCTAssertEqual(board.items.first?.id, "sess-1")
    }

    func testMultiSessionHostBuildsStableOrderedBoardMaxFour() {
        let pulse = WidgetPulseSnapshot(
            updatedAt: 2_500,
            privateMode: false,
            totalWorking: 3,
            totalNeedsYou: 1,
            totalFailed: 1,
            totalCompleted: 1,
            hosts: [
                host("studio", working: 3, needsYou: 1, failed: 1),
                host("other", working: 2)
            ],
            items: [
                item("work-new", hostId: "studio", status: "working", agent: "agy", title: "New build", updatedAt: 2_490),
                item("work-old", hostId: "studio", status: "working", agent: "claude", title: "Existing build", updatedAt: 2_100),
                item("work-mid", hostId: "studio", status: "working", agent: "pi", title: "Middle build", updatedAt: 2_300),
                item("fail-1", hostId: "studio", status: "failed", agent: "codex", title: "Tests failed", updatedAt: 2_200),
                item("attn-1", hostId: "studio", status: "attention", agent: "claude", title: "Approve deploy", updatedAt: 2_050),
                item("done-1", hostId: "studio", status: "completed", agent: "dsh", title: "Finished lint", updatedAt: 2_499),
                item("other-1", hostId: "other", status: "attention", agent: "claude", title: "Other host", updatedAt: 2_500)
            ]
        )

        // Prior order had work-old before work-mid; within the same working band, work-old must keep its slot
        // ahead of work-mid and ahead of newly arriving work-new even though work-new has a newer updatedAt.
        let board = LiveActivityLocalBoard.build(
            forHostId: "studio",
            from: pulse,
            previousItemIDs: ["attn-1", "fail-1", "work-old", "work-mid"]
        )

        XCTAssertEqual(board.status, "attention")
        XCTAssertEqual(board.title, "")
        XCTAssertEqual(board.agent, "")
        XCTAssertEqual(board.project, "")
        XCTAssertEqual(board.counts, .init(working: 3, attention: 1, failed: 1, completed: 1))
        XCTAssertEqual(board.totalCount, 6)
        XCTAssertEqual(board.items.count, 4)
        XCTAssertEqual(board.items.map(\.id), ["attn-1", "fail-1", "work-old", "work-mid"])
    }

    func testPrivateModeEmitsExactCountsWithZeroItemsAndZeroPlaintext() {
        let pulse = WidgetPulseSnapshot(
            updatedAt: 3_000,
            privateMode: true,
            totalWorking: 2,
            totalNeedsYou: 1,
            totalFailed: 1,
            totalCompleted: 0,
            hosts: [host("studio", working: 2, needsYou: 1, failed: 1)],
            items: [
                item("secret-1", hostId: "studio", status: "attention", agent: "claude",
                     title: "Top secret title", project: "SecretRepo", updatedAt: 2_990)
            ]
        )

        let board = LiveActivityLocalBoard.build(forHostId: "studio", from: pulse)

        XCTAssertTrue(board.privateMode)
        XCTAssertEqual(board.status, "attention")
        XCTAssertEqual(board.counts, .init(working: 2, attention: 1, failed: 1, completed: 0))
        XCTAssertEqual(board.totalCount, 4)
        XCTAssertTrue(board.items.isEmpty)
        XCTAssertEqual(board.title, "")
        XCTAssertEqual(board.agent, "")
        XCTAssertEqual(board.project, "")
        XCTAssertEqual(board.updatedAt, 3_000)
    }

    func testUnknownOrEmptyHostFallsBackToWaiting() {
        let pulse = WidgetPulseSnapshot(
            updatedAt: 4_000,
            privateMode: false,
            totalWorking: 1,
            hosts: [host("other", working: 1)],
            items: [item("other-1", hostId: "other", status: "working", title: "Other", updatedAt: 3_990)]
        )

        let unknownBoard = LiveActivityLocalBoard.build(forHostId: "studio", from: pulse)
        XCTAssertEqual(unknownBoard.status, "waiting")
        XCTAssertEqual(unknownBoard.counts, .init(working: 0, attention: 0, failed: 0, completed: 0))
        XCTAssertEqual(unknownBoard.totalCount, 0)
        XCTAssertTrue(unknownBoard.items.isEmpty)
        XCTAssertEqual(unknownBoard.title, "")
        XCTAssertEqual(unknownBoard.agent, "")
        XCTAssertEqual(unknownBoard.project, "")

        let emptyHostPulse = WidgetPulseSnapshot(
            updatedAt: 4_010,
            privateMode: false,
            hosts: [host("studio", working: 0, needsYou: 0, failed: 0)],
            items: []
        )
        let emptyBoard = LiveActivityLocalBoard.build(forHostId: "studio", from: emptyHostPulse)
        XCTAssertEqual(emptyBoard.status, "waiting")
        XCTAssertEqual(emptyBoard.totalCount, 0)
        XCTAssertTrue(emptyBoard.items.isEmpty)
    }

    func testUrgentAttentionOrFailedTransitionAppliesImmediatelyWithoutCoalesceDelay() {
        let working = LiveActivityBoardSnapshot(
            status: "working",
            title: "Build app",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 1_000,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "claude", title: "Build app", project: "Shinphony", updatedAt: 1_000)],
            totalCount: 1
        )
        let attention = LiveActivityBoardSnapshot(
            status: "attention",
            title: "Approve migration",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 1_001,
            counts: .init(working: 0, attention: 1),
            items: [.init(id: "s1", status: "attention", agent: "claude", title: "Approve migration", project: "Shinphony", updatedAt: 1_001)],
            totalCount: 1
        )
        let failed = LiveActivityBoardSnapshot(
            status: "failed",
            title: "Build failed",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 1_002,
            counts: .init(working: 0, failed: 1),
            items: [.init(id: "s1", status: "failed", agent: "claude", title: "Build failed", project: "Shinphony", updatedAt: 1_002)],
            totalCount: 1
        )
        let waiting = LiveActivityBoardSnapshot(
            status: "waiting",
            updatedAt: 1_000,
            counts: .init(),
            items: [],
            totalCount: 0
        )

        // Only 1 second after lastAppliedAt (well inside the 5s non-urgent window) — urgent transitions fire immediately.
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: working, next: attention, lastAppliedAt: 1_000, now: 1_001, force: false))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: working, next: failed, lastAppliedAt: 1_000, now: 1_001, force: false))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: waiting, next: working, lastAppliedAt: 1_000, now: 1_001, force: false))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: working, next: waiting, lastAppliedAt: 1_000, now: 1_001, force: false))
    }

    func testNonUrgentWorkingTickCoalescesWithinFiveSecondsAndDeduplicatesIdenticalState() {
        let initial = LiveActivityBoardSnapshot(
            status: "working",
            title: "Step 1",
            agent: "codex",
            project: "Shinphony",
            updatedAt: 1_000,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "codex", title: "Step 1", project: "Shinphony", updatedAt: 1_000)],
            totalCount: 1
        )
        let identicalLater = LiveActivityBoardSnapshot(
            status: "working",
            title: "Step 1",
            agent: "codex",
            project: "Shinphony",
            updatedAt: 1_030,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "codex", title: "Step 1", project: "Shinphony", updatedAt: 1_000)],
            totalCount: 1
        )
        let workingTick = LiveActivityBoardSnapshot(
            status: "working",
            title: "Step 2",
            agent: "codex",
            project: "Shinphony",
            updatedAt: 1_004,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "codex", title: "Step 2", project: "Shinphony", updatedAt: 1_004)],
            totalCount: 1
        )

        // Identical content deduplicates even after >5s when not forced.
        XCTAssertTrue(initial.isContentEqual(to: identicalLater))
        XCTAssertFalse(LiveActivityLocalBoard.shouldApplyUpdate(previous: initial, next: identicalLater, lastAppliedAt: 1_000, now: 1_030, force: false))

        // Non-urgent content tick coalesces within 5s (<5s skipped, >=5s allowed, force allowed).
        XCTAssertFalse(LiveActivityLocalBoard.shouldApplyUpdate(previous: initial, next: workingTick, lastAppliedAt: 1_000, now: 1_004, force: false))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: initial, next: workingTick, lastAppliedAt: 1_000, now: 1_005, force: false))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: initial, next: workingTick, lastAppliedAt: 1_000, now: 1_002, force: true))
    }

    func testForceRefreshSkipsIdenticalStateUnderSixtySecondsAndAllowsAtSixtySeconds() {
        let base = LiveActivityBoardSnapshot(
            status: "working",
            title: "Indexing",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 5_000,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "claude", title: "Indexing", project: "Shinphony", updatedAt: 5_000)],
            totalCount: 1
        )
        let sameAt59 = LiveActivityBoardSnapshot(
            status: "working",
            title: "Indexing",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 5_059,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "claude", title: "Indexing", project: "Shinphony", updatedAt: 5_000)],
            totalCount: 1
        )
        let sameAt60 = LiveActivityBoardSnapshot(
            status: "working",
            title: "Indexing",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 5_060,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "claude", title: "Indexing", project: "Shinphony", updatedAt: 5_000)],
            totalCount: 1
        )

        XCTAssertFalse(LiveActivityLocalBoard.shouldApplyUpdate(previous: base, next: sameAt59, lastAppliedAt: 5_000, now: 5_059, force: true))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(previous: base, next: sameAt60, lastAppliedAt: 5_000, now: 5_060, force: true))
        XCTAssertFalse(LiveActivityLocalBoard.shouldApplyUpdate(previous: base, next: sameAt60, lastAppliedAt: 5_000, now: 5_060, force: false))
    }

    func testPreservesActiveRemoteQuestionPromptAndNeverRegressesToWaiting() {
        // Active remote question prompt within 300s window is preserved.
        XCTAssertTrue(LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: "question", existingUpdatedAt: 2_000, localUpdatedAt: 2_000))
        XCTAssertTrue(LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: "question", existingUpdatedAt: 2_050, localUpdatedAt: 2_000))
        XCTAssertTrue(LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: "question", existingUpdatedAt: 1_700, localUpdatedAt: 2_000))
        XCTAssertFalse(LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: "question", existingUpdatedAt: 1_699, localUpdatedAt: 2_000))
        XCTAssertFalse(LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: "task_complete", existingUpdatedAt: 2_050, localUpdatedAt: 2_000))
        XCTAssertFalse(LiveActivityLocalBoard.shouldPreserveExistingRemotePrompt(
            existingCategory: nil, existingUpdatedAt: 2_050, localUpdatedAt: 2_000))

        // Cold-launch empty waiting snapshot must not emit an initial update.
        let waiting = LiveActivityBoardSnapshot(status: "waiting", updatedAt: 2_000, counts: .init(), items: [], totalCount: 0)
        XCTAssertFalse(LiveActivityLocalBoard.shouldApplyUpdate(
            previous: nil, next: waiting, lastAppliedAt: nil, now: 2_000, force: false))

        // Fresher remote non-waiting state must never be regressed back to waiting.
        XCTAssertTrue(LiveActivityLocalBoard.shouldSkipRegressionToWaiting(
            existingStatus: "working", existingUpdatedAt: 2_010, local: waiting))
        XCTAssertTrue(LiveActivityLocalBoard.shouldSkipRegressionToWaiting(
            existingStatus: "attention", existingUpdatedAt: 2_010, local: waiting))
        XCTAssertFalse(LiveActivityLocalBoard.shouldSkipRegressionToWaiting(
            existingStatus: "working", existingUpdatedAt: 1_990, local: waiting))
        XCTAssertFalse(LiveActivityLocalBoard.shouldSkipRegressionToWaiting(
            existingStatus: "ended", existingUpdatedAt: 2_010, local: waiting))

        let working = LiveActivityBoardSnapshot(
            status: "working",
            title: "Build",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 2_000,
            counts: .init(working: 1),
            items: [.init(id: "s1", status: "working", agent: "claude", title: "Build", project: "Shinphony", updatedAt: 2_000)],
            totalCount: 1
        )
        XCTAssertFalse(LiveActivityLocalBoard.shouldSkipRegressionToWaiting(
            existingStatus: "working", existingUpdatedAt: 2_010, local: working))
    }

    func testPerHostProjectionPreventsMultiHostStarvationAndPreservesFourthHost() {
        let now = Date(timeIntervalSince1970: 5_000)

        func row(_ id: String, _ activity: String, agent: String = "claude", time: Int = 4_990) -> TreeConversation {
            .init(
                id: id,
                title: id,
                agent: agent,
                activity: activity,
                updatedAt: Date(timeIntervalSince1970: TimeInterval(time))
            )
        }

        func machine(_ id: String, _ rows: [TreeConversation]) -> TreeMachine {
            .init(
                server: .init(id: id, name: id, host: "example.test", port: 22, username: "test"),
                connected: true,
                stateLabel: "",
                groups: [.init(id: "g", label: "Group", kind: .other, conversations: rows)]
            )
        }

        // hostA fills all 4 global WidgetKit item slots with attention tasks;
        // hostB has 2 working + 1 completed task; hostC has 1 failed task;
        // hostD is the 4th-ranked active host (dropped by global .prefix(3)).
        let tree = ConversationTree(machines: [
            machine("hostA", [
                row("a1", "approval", time: 4_999),
                row("a2", "approval", time: 4_998),
                row("a3", "approval", time: 4_997),
                row("a4", "approval", time: 4_996)
            ]),
            machine("hostB", [
                row("b1", "working", agent: "codex", time: 4_950),
                row("b2", "working", agent: "claude", time: 4_940),
                row("b3", "done", agent: "pi", time: 4_930)
            ]),
            machine("hostC", [
                row("c1", "failed", agent: "agy", time: 4_920)
            ]),
            machine("hostD", [
                row("d1", "working", agent: "codex", time: 4_910)
            ])
        ])

        let pulsesByHost = LiveActivityLocalBoard.buildPulsesByHost(
            tree: tree,
            needsYou: [],
            privateMode: false,
            now: now
        )

        // Followed hostB must retain all of its items and completed count instead of being starved to [].
        guard let hostBPulse = pulsesByHost["hostB"] else {
            return XCTFail("Expected un-starved pulse for hostB")
        }
        let hostBBoard = LiveActivityLocalBoard.build(forHostId: "hostB", from: hostBPulse)
        XCTAssertEqual(hostBBoard.status, "working")
        XCTAssertEqual(hostBBoard.counts, .init(working: 2, attention: 0, failed: 0, completed: 1))
        XCTAssertEqual(hostBBoard.totalCount, 3)
        XCTAssertEqual(hostBBoard.items.count, 3)
        XCTAssertFalse(hostBBoard.privateMode)

        // 4th-ranked active hostD must NOT be dropped to "waiting".
        guard let hostDPulse = pulsesByHost["hostD"] else {
            return XCTFail("Expected un-starved pulse for 4th hostD")
        }
        let hostDBoard = LiveActivityLocalBoard.build(forHostId: "hostD", from: hostDPulse)
        XCTAssertEqual(hostDBoard.status, "working")
        XCTAssertEqual(hostDBoard.counts, .init(working: 1, attention: 0, failed: 0, completed: 0))
        XCTAssertEqual(hostDBoard.totalCount, 1)
        XCTAssertEqual(hostDBoard.items.count, 1)
        XCTAssertEqual(hostDBoard.title, "d1")
        XCTAssertEqual(hostDBoard.agent, "codex")

        // Private mode still strips plaintext items per host while preserving exact per-host counts.
        let privatePulses = LiveActivityLocalBoard.buildPulsesByHost(
            tree: tree,
            needsYou: [],
            privateMode: true,
            now: now
        )
        let privateBBoard = LiveActivityLocalBoard.build(forHostId: "hostB", from: privatePulses["hostB"]!)
        XCTAssertTrue(privateBBoard.privateMode)
        XCTAssertEqual(privateBBoard.counts, .init(working: 2, attention: 0, failed: 0, completed: 1))
        XCTAssertTrue(privateBBoard.items.isEmpty)
    }

    func testContentEqualityIgnoresPerItemUpdatedAtChurn() {
        let board1 = LiveActivityBoardSnapshot(
            status: "working",
            updatedAt: 1_000,
            counts: .init(working: 2),
            items: [
                .init(id: "s1", status: "working", agent: "claude", title: "Compile app", project: "Shinphony", updatedAt: 1_000),
                .init(id: "s2", status: "working", agent: "codex", title: "Run tests", project: "Shinphony", updatedAt: 990)
            ],
            totalCount: 2
        )
        let boardAfterDiscoveryTick = LiveActivityBoardSnapshot(
            status: "working",
            updatedAt: 1_015,
            counts: .init(working: 2),
            items: [
                .init(id: "s1", status: "working", agent: "claude", title: "Compile app", project: "Shinphony", updatedAt: 1_015),
                .init(id: "s2", status: "working", agent: "codex", title: "Run tests", project: "Shinphony", updatedAt: 1_015)
            ],
            totalCount: 2
        )
        let boardWithTitleChange = LiveActivityBoardSnapshot(
            status: "working",
            updatedAt: 1_015,
            counts: .init(working: 2),
            items: [
                .init(id: "s1", status: "working", agent: "claude", title: "Link binary", project: "Shinphony", updatedAt: 1_015),
                .init(id: "s2", status: "working", agent: "codex", title: "Run tests", project: "Shinphony", updatedAt: 1_015)
            ],
            totalCount: 2
        )

        XCTAssertTrue(board1.isContentEqual(to: boardAfterDiscoveryTick))
        XCTAssertFalse(LiveActivityLocalBoard.shouldApplyUpdate(
            previous: board1,
            next: boardAfterDiscoveryTick,
            lastAppliedAt: 1_000,
            now: 1_015,
            force: false
        ))

        XCTAssertFalse(board1.isContentEqual(to: boardWithTitleChange))
        XCTAssertTrue(LiveActivityLocalBoard.shouldApplyUpdate(
            previous: board1,
            next: boardWithTitleChange,
            lastAppliedAt: 1_000,
            now: 1_015,
            force: false
        ))
    }

    func testPreservedRemoteQuestionClampsAttentionCountAtLeastOne() {
        let localWorkingOnly = LiveActivityBoardSnapshot(
            status: "working",
            title: "Build",
            agent: "claude",
            project: "Shinphony",
            updatedAt: 2_000,
            counts: .init(working: 1, attention: 0, failed: 0, completed: 0),
            items: [.init(id: "s1", status: "working", agent: "claude", title: "Build", project: "Shinphony", updatedAt: 2_000)],
            totalCount: 1
        )

        let clamped = LiveActivityLocalBoard.preservedRemotePromptCounts(
            preservedStatus: "attention",
            board: localWorkingOnly
        )
        XCTAssertEqual(clamped.counts, .init(working: 1, attention: 1, failed: 0, completed: 0))
        XCTAssertEqual(clamped.totalCount, 2)

        // When local board already has >= 2 attention items, preserve the higher count without shrinking.
        let localWithTwoAttention = LiveActivityBoardSnapshot(
            status: "attention",
            updatedAt: 2_005,
            counts: .init(working: 1, attention: 2, failed: 0, completed: 1),
            items: [],
            totalCount: 4
        )
        let keptHigher = LiveActivityLocalBoard.preservedRemotePromptCounts(
            preservedStatus: "attention",
            board: localWithTwoAttention
        )
        XCTAssertEqual(keptHigher.counts, .init(working: 1, attention: 2, failed: 0, completed: 1))
        XCTAssertEqual(keptHigher.totalCount, 4)

        // Non-attention preserved status does not fabricate attention count.
        let nonAttention = LiveActivityLocalBoard.preservedRemotePromptCounts(
            preservedStatus: "working",
            board: localWorkingOnly
        )
        XCTAssertEqual(nonAttention.counts, .init(working: 1, attention: 0, failed: 0, completed: 0))
        XCTAssertEqual(nonAttention.totalCount, 1)
    }

    func testInitialSeedFreshnessTTLRejectsStaleSnapshotOver300Seconds() {
        XCTAssertTrue(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 1_000, now: 1_000))
        XCTAssertTrue(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 1_000, now: 1_300))
        XCTAssertFalse(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 1_000, now: 1_301))
        XCTAssertFalse(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 1_000, now: 3_400))
        XCTAssertFalse(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 0, now: 1_000))
        XCTAssertTrue(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 1_000, now: 1_060, maxAgeSeconds: 60))
        XCTAssertFalse(LiveActivityLocalBoard.isFreshForInitialSeed(snapshotUpdatedAt: 1_000, now: 1_061, maxAgeSeconds: 60))
    }
}
