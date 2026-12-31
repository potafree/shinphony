import Foundation
import XCTest
@testable import Sessions

/// Port of the logic half of flutter_test/terminal_tmux_history_ui_test.dart:
/// the per-session cache, prefetch, gesture entry (join/wait/fallback), paging
/// threshold, exits and cooldowns. The overlay, pill and selection toolbar are
/// App UI and are skipped in STATE-NR-35 with the owning task named.
final class TmuxHistoryCoordinatorTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000_000)

    private func makeCoordinator(
        _ fake: FakeHistorySideband
    ) -> TmuxHistoryCoordinator {
        TmuxHistoryCoordinator(runner: fake.run)
    }

    private func openHistory(
        _ coordinator: TmuxHistoryCoordinator, fake: FakeHistorySideband
    ) async throws {
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()
        XCTAssertEqual(fake.captureExecutions, 1)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .entered(stale: false))
    }

    func testScrollUpEntersHistoryWithExactlyOneFetch() async throws {
        let fake = FakeHistorySideband(historySize: 3000)
        let coordinator = makeCoordinator(fake)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .waiting)
        await coordinator.waitForIdle()
        let mode = try XCTUnwrap(coordinator.mode)
        XCTAssertEqual(fake.captureExecutions, 1)
        XCTAssertTrue(mode.snapshot.history.contains("row 1000"))
        XCTAssertTrue(mode.snapshot.screen.contains("screen-23"))
        XCTAssertEqual(coordinator.takePendingDelta(), 120, accuracy: 0.001)
        XCTAssertTrue(
            fake.commands.filter { $0.contains("copy-mode ") }.isEmpty,
            "the local snapshot must not enter copy-mode on the server")
        XCTAssertTrue(fake.commands.filter { $0.contains("send-keys -X") }.isEmpty)
    }

    func testInPageScrollingNeverFetchesAndTopThresholdPagesOnce() async throws {
        let fake = FakeHistorySideband(historySize: 5000)
        let coordinator = makeCoordinator(fake)
        try await openHistory(coordinator, fake: fake)
        let maxPixels = 2000.0 * 18
        let viewport = 500.0

        // A fling inside the snapshot is local: no round trip, no fetch.
        let inside = await coordinator.noteScrolled(
            pixels: maxPixels - 500, maxPixels: maxPixels, minPixels: 0,
            viewport: viewport, pane: HistoryFixture.pane,
            environment: HistoryFixture.environment, now: start)
        XCTAssertEqual(inside, .none)
        XCTAssertEqual(fake.captureExecutions, 1)

        // Reaching within one screen of the top asks for the next 1000 lines.
        let threshold = await coordinator.noteScrolled(
            pixels: 400, maxPixels: maxPixels, minPixels: 0, viewport: viewport,
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        XCTAssertEqual(threshold, .pageRequested)
        XCTAssertEqual(fake.captureExecutions, 2)
        let last = try XCTUnwrap(fake.commands.last { $0.contains("capture-pane") })
        XCTAssertTrue(last.contains(TmuxHistory.pageMarker), last)
        XCTAssertTrue(last.contains("since=5000; covered=2000;"), last)
        XCTAssertEqual(coordinator.mode?.snapshot.coveredRows, 3000)
        XCTAssertEqual(coordinator.mode?.snapshot.history.first, "row 2000")

        // At most one fetch per threshold: the same offset does not ask again.
        let again = await coordinator.noteScrolled(
            pixels: 400, maxPixels: maxPixels + 1000 * 18, minPixels: 0,
            viewport: viewport, pane: HistoryFixture.pane,
            environment: HistoryFixture.environment, now: start)
        XCTAssertEqual(again, .none)
        XCTAssertEqual(fake.captureExecutions, 2)
    }

    func testScrollingBackToTheBottomReturnsToLive() async throws {
        let fake = FakeHistorySideband()
        let coordinator = makeCoordinator(fake)
        try await openHistory(coordinator, fake: fake)
        let result = await coordinator.noteScrolled(
            pixels: 2000, maxPixels: 2000, minPixels: 0, viewport: 500,
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        XCTAssertEqual(result, .exited(.bottom))
        XCTAssertNil(coordinator.mode)
        XCTAssertEqual(coordinator.lastExitReason, .bottom)
        XCTAssertEqual(fake.captureExecutions, 1)
    }

    func testPillReturnsToLive() async throws {
        let fake = FakeHistorySideband()
        let coordinator = makeCoordinator(fake)
        try await openHistory(coordinator, fake: fake)
        coordinator.exit(.pill)
        XCTAssertNil(coordinator.mode)
        XCTAssertEqual(coordinator.lastExitReason, .pill)
    }

    func testIMEInputReturnsToLive() async throws {
        let fake = FakeHistorySideband()
        let coordinator = makeCoordinator(fake)
        try await openHistory(coordinator, fake: fake)
        XCTAssertTrue(coordinator.noteInput())
        XCTAssertNil(coordinator.mode)
        XCTAssertEqual(coordinator.lastExitReason, .input)
        XCTAssertFalse(coordinator.noteInput(), "already live: nothing to leave")
    }

    func testLiveOutputFreezesSnapshotAndSetsPillDot() async throws {
        let fake = FakeHistorySideband()
        let coordinator = makeCoordinator(fake)
        try await openHistory(coordinator, fake: fake)
        let before = try XCTUnwrap(coordinator.mode).snapshot
        XCTAssertEqual(
            coordinator.noteLiveOutput(pane: HistoryFixture.pane), .markedStale)
        let mode = try XCTUnwrap(coordinator.mode, "output must not close it")
        XCTAssertEqual(mode.snapshot, before, "the snapshot is frozen")
        XCTAssertTrue(mode.newOutput)
        XCTAssertEqual(
            coordinator.noteLiveOutput(pane: HistoryFixture.pane), .none,
            "the dot is already set")
    }

    func testTouchDownPrefetchesPageZeroSoDragCostsNoFetch() async throws {
        let fake = FakeHistorySideband()
        let coordinator = makeCoordinator(fake)
        // A pointer lands and lifts without scrolling: the page is fetched,
        // history stays closed.
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()
        XCTAssertEqual(fake.captureExecutions, 1)
        XCTAssertNil(coordinator.mode)
        // The scroll now enters from that page: still one fetch in total.
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .entered(stale: false))
        XCTAssertNotNil(coordinator.mode)
        XCTAssertEqual(fake.captureExecutions, 1, "no round trip for the drag itself")
    }

    func testSecondPrefetchWhileFetchingRunsOneCommand() async throws {
        let fake = FakeHistorySideband(delay: 0.3)
        let coordinator = makeCoordinator(fake)
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        XCTAssertTrue(coordinator.isFetching)
        // A second touch-down lands before the answer: it joins, not duplicates.
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()
        XCTAssertEqual(
            fake.captureExecutions, 1,
            "two rapid prefetches are one remote sync")
    }

    func testSnapshotLandingMidDragKeepsTheSameGesture() async throws {
        let fake = FakeHistorySideband(delay: 0.5)
        let coordinator = makeCoordinator(fake)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 60, now: start),
            .waiting)
        XCTAssertEqual(coordinator.forwardGesture(30), .accumulated)
        XCTAssertNil(coordinator.mode)
        await coordinator.waitForIdle()
        XCTAssertEqual(
            fake.commands.filter { $0.contains("history_size") }.count, 1,
            "the gesture joins the in-flight fetch, no second probe")
        XCTAssertNotNil(coordinator.mode, "the page lands mid-drag")
        XCTAssertEqual(fake.captureExecutions, 1)
        XCTAssertEqual(coordinator.takePendingDelta(), 90, accuracy: 0.001)
        XCTAssertEqual(coordinator.forwardGesture(40), .forward(40))
    }

    func testLiveOutputKeepsPrefetchedPageAndRefreshesIt() async throws {
        let fake = FakeHistorySideband()
        let coordinator = makeCoordinator(fake)
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()
        XCTAssertEqual(fake.captureExecutions, 1)

        // The bottom moved: the cached page is stale but still opens at once.
        var moved = HistoryFixture.pane
        moved.liveGeneration = 1
        XCTAssertEqual(coordinator.noteLiveOutput(pane: moved), .none)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: moved, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .entered(stale: true))
        XCTAssertNotNil(coordinator.mode)
        await coordinator.waitForIdle()
        XCTAssertEqual(fake.captureExecutions, 2, "one refresh for a moved bottom")
        XCTAssertEqual(fake.syncRows.last, TmuxHistory.syncOverlap, "incremental")
    }

    func testSecondPaneFallsBackToTodaysScrollPath() async throws {
        let fake = FakeHistorySideband(panes: 2)
        let coordinator = makeCoordinator(fake)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .waiting)
        await coordinator.waitForIdle()
        XCTAssertNil(coordinator.mode)
        let fallback = try XCTUnwrap(coordinator.takeFallback())
        XCTAssertEqual(fallback.reason, "ineligible")
        XCTAssertEqual(fallback.delta, 120, accuracy: 0.001)
        XCTAssertEqual(fake.captureExecutions, 1)

        // One probe, then the cooldown keeps the next steps off the capture.
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .fallback(delta: 120))
        XCTAssertEqual(fake.captureExecutions, 1)
        XCTAssertEqual(
            fake.commands.filter { $0.contains("history_size") }.count, 1,
            "no second probe while the multi-pane answer is fresh")
    }

    func testFailedFetchFallsBackForThatGesture() async throws {
        let fake = FakeHistorySideband(failCapture: true)
        let coordinator = makeCoordinator(fake)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .waiting)
        await coordinator.waitForIdle()
        XCTAssertNil(coordinator.mode)
        let fallback = try XCTUnwrap(coordinator.takeFallback())
        XCTAssertEqual(fallback.reason, "command")
        XCTAssertEqual(fallback.delta, 120, accuracy: 0.001)
    }

    func testDroppedInFlightPrefetchDoesNotSwallowTheGesture() async throws {
        let fake = FakeHistorySideband(delay: 0.3)
        let coordinator = makeCoordinator(fake)
        // A spinner redraw while the touch-down fetch is in flight.
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 60, now: start),
            .waiting)
        XCTAssertEqual(coordinator.forwardGesture(30), .accumulated)
        await coordinator.waitForIdle()
        XCTAssertNotNil(
            coordinator.mode, "the gesture waits for the fetch it joined, then enters")
        XCTAssertNil(coordinator.takeFallback(), "nothing went remote")
        XCTAssertEqual(fake.captureExecutions, 1)
    }

    func testLiveOutputDoesNotInvalidateCachedSnapshot() async throws {
        let fake = FakeHistorySideband(delay: 0.3)
        let coordinator = makeCoordinator(fake)
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()
        XCTAssertEqual(fake.captureExecutions, 1)

        var moved = HistoryFixture.pane
        moved.liveGeneration = 1
        XCTAssertEqual(coordinator.noteLiveOutput(pane: moved), .none)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: moved, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .entered(stale: true))
        XCTAssertNotNil(
            coordinator.mode,
            "the cached snapshot opens at once, before any refresh lands")
        XCTAssertTrue(
            try XCTUnwrap(coordinator.mode).newOutput,
            "output after the cache is marked until the refresh lands")
        // The entry itself is synchronous (`beginGesture` is not async), so it
        // never waited for the refresh; the refresh then lands on its own.
        await coordinator.waitForIdle()
        XCTAssertNotNil(coordinator.mode)
        XCTAssertEqual(fake.captureExecutions, 2)
    }

    func testSlowFirstFetchDoesNotFallBackToRemoteSteps() async throws {
        XCTAssertEqual(TmuxHistory.syncTimeout, 12)
        let fake = FakeHistorySideband(delay: 0.5)
        let coordinator = makeCoordinator(fake)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .waiting)
        XCTAssertEqual(coordinator.forwardGesture(30), .accumulated)
        XCTAssertNil(coordinator.mode)
        XCTAssertNil(
            coordinator.takeFallback(),
            "a slow first fetch says so instead of stepping remotely")
        XCTAssertTrue(
            fake.commands.allSatisfy {
                $0.contains(TmuxHistory.syncMarker) || $0.contains(TmuxHistory.pageMarker)
            },
            "no per-step remote scroll while the first page is slow")
        await coordinator.waitForIdle()
        XCTAssertNotNil(coordinator.mode)
        XCTAssertNil(coordinator.takeFallback())
    }

    func testIncrementalRefreshFetchesOnlyNewLines() async throws {
        let fake = FakeHistorySideband(historySize: 5000)
        let coordinator = makeCoordinator(fake)
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()
        XCTAssertEqual(fake.syncRows, [TmuxHistory.coldLines], "one cold sync")

        fake.grow(5)
        var moved = HistoryFixture.pane
        moved.liveGeneration = 1
        XCTAssertEqual(coordinator.noteLiveOutput(pane: moved), .none)
        XCTAssertEqual(
            coordinator.beginGesture(
                pane: moved, environment: HistoryFixture.environment,
                delta: 120, now: start),
            .entered(stale: true))
        await coordinator.waitForIdle()

        XCTAssertEqual(fake.syncRows.count, 2)
        XCTAssertEqual(
            fake.syncRows.last, 5 + TmuxHistory.syncOverlap,
            "only the added lines plus the alignment overlap")
        let mode = try XCTUnwrap(coordinator.mode)
        XCTAssertEqual(mode.snapshot.history.last, "row 5004")
        XCTAssertEqual(mode.snapshot.history.count, TmuxHistory.coldLines + 5)
        XCTAssertEqual(mode.snapshot.history.first, "row 3000")
    }

    func testWarmupRespectsQuietIntervalAndIneligibleBackoff() async throws {
        let fake = FakeHistorySideband(historySize: 5000)
        let coordinator = makeCoordinator(fake)
        coordinator.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await coordinator.waitForIdle()

        var moved = HistoryFixture.pane
        moved.liveGeneration = 1
        XCTAssertFalse(
            coordinator.warmupDue(
                pane: moved, environment: HistoryFixture.environment,
                now: start.addingTimeInterval(5)),
            "at most one warm-up refresh in the quiet window")
        XCTAssertTrue(
            coordinator.warmupDue(
                pane: moved, environment: HistoryFixture.environment,
                now: start.addingTimeInterval(11)))

        // A pane that cannot use the snapshot is not warmed for 60 s.
        let panes = FakeHistorySideband(historySize: 5000, panes: 3)
        let other = makeCoordinator(panes)
        other.prefetch(
            pane: HistoryFixture.pane, environment: HistoryFixture.environment,
            now: start)
        await other.waitForIdle()
        XCTAssertFalse(
            other.warmupDue(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                now: start.addingTimeInterval(30)))
        XCTAssertTrue(
            other.warmupDue(
                pane: HistoryFixture.pane, environment: HistoryFixture.environment,
                now: start.addingTimeInterval(61)))
    }
}
