import Foundation
import XCTest
@testable import Sessions

final class TmuxTouchScrollTests: XCTestCase {
    private func env(
        connected: Bool = true,
        isMobile: Bool = true,
        autoDetected: Bool = true,
        mouseReportScroll: Bool = false,
        canUseSideband: Bool = true,
        hasTmuxPrefix: Bool = true,
        localAtEdge: Bool = false,
        localScrollbackLines: Int = 0
    ) -> TmuxTouchScrollEnvironment {
        TmuxTouchScrollEnvironment(
            connected: connected, isMobile: isMobile,
            autoDetected: autoDetected, mouseReportScroll: mouseReportScroll,
            canUseSideband: canUseSideband, hasTmuxPrefix: hasTmuxPrefix,
            localAtEdge: localAtEdge, localScrollbackLines: localScrollbackLines)
    }

    // MARK: - scroll math (terminal_scroll_math_test.dart)

    func testScrollHandlerIgnoresSubTickMovement() {
        XCTAssertEqual(TmuxTouchScroll.eventDelta(17, lineHeight: 14), 0)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(-17, lineHeight: 14), 0)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(.nan, lineHeight: 14), 0)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(100, lineHeight: 0), 0)
    }

    func testScrollHandlerKeepsScrollEventsLineGranular() {
        XCTAssertEqual(TmuxTouchScroll.eventDelta(18, lineHeight: 14), 1)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(-18, lineHeight: 14), -1)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(54, lineHeight: 14), 3)
    }

    func testScrollHandlerCapsLargeGestureBursts() {
        XCTAssertEqual(TmuxTouchScroll.eventDelta(720, lineHeight: 14), 8)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(-720, lineHeight: 14), -8)
    }

    func testScrollHandlerRespectsLargerTerminalLineHeights() {
        XCTAssertEqual(TmuxTouchScroll.eventDelta(19, lineHeight: 24), 0)
        XCTAssertEqual(TmuxTouchScroll.eventDelta(24, lineHeight: 24), 1)
    }

    func testFastDragIsBoundedPerFrameAndKeepsTheTotal() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 14)
        dispatcher.moveTo(720)
        var frames: [Int] = []
        while dispatcher.pendingEvents != 0 { frames.append(dispatcher.takeFrame()) }
        XCTAssertEqual(frames, [8, 8, 8, 8, 8])
        XCTAssertEqual(frames.map(abs).reduce(0, +), 40)
    }

    func testSubTickTravelIsCarriedNotDropped() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 14)
        dispatcher.moveTo(10)
        XCTAssertEqual(dispatcher.takeFrame(), 0)
        dispatcher.moveTo(18)
        XCTAssertEqual(dispatcher.takeFrame(), 1)
        dispatcher.moveTo(26)
        XCTAssertEqual(dispatcher.takeFrame(), 0)
        dispatcher.moveTo(36)
        XCTAssertEqual(dispatcher.takeFrame(), 1)
        XCTAssertEqual(dispatcher.pendingEvents, 0)
    }

    func testJumpLargerThanOneFrameCarriesOverLaterFrames() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 24)
        dispatcher.moveTo(24 * 12)
        XCTAssertEqual(dispatcher.takeFrame(), 8)
        XCTAssertEqual(dispatcher.pendingEvents, 4)
        XCTAssertEqual(dispatcher.takeFrame(), 4)
        XCTAssertEqual(dispatcher.pendingEvents, 0)
    }

    func testDirectionFollowsTheOffset() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 14)
        dispatcher.moveTo(-36)
        XCTAssertEqual(dispatcher.takeFrame(), -2)
        dispatcher.moveTo(0)
        XCTAssertEqual(dispatcher.takeFrame(), 2)
    }

    func testResetToDropsTravelAnotherHandlerConsumed() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 14)
        dispatcher.moveTo(90)
        dispatcher.resetTo(90)
        XCTAssertEqual(dispatcher.pendingEvents, 0)
        XCTAssertEqual(dispatcher.takeFrame(), 0)
    }

    func testNewLineHeightChangesTheTickDistance() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 14)
        XCTAssertEqual(dispatcher.tickDistance, 18)
        dispatcher.lineHeight = 30
        XCTAssertEqual(dispatcher.tickDistance, 30)
        dispatcher.moveTo(29)
        XCTAssertEqual(dispatcher.takeFrame(), 0)
        dispatcher.moveTo(30)
        XCTAssertEqual(dispatcher.takeFrame(), 1)
    }

    func testTakeAllMergesOwedTravelIntoOneCappedBatch() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 18)
        dispatcher.moveTo(-18.0 * 30)
        XCTAssertEqual(dispatcher.takeAll(), -TmuxScrollDispatcher.maxMomentumEvents)
        XCTAssertEqual(dispatcher.takeAll(), -6)
        XCTAssertEqual(dispatcher.takeAll(), 0)
    }

    func testDropBacklogBeyondForgetsTravelASlowLinkCannotUse() {
        var dispatcher = TmuxScrollDispatcher(lineHeight: 18)
        dispatcher.moveTo(18.0 * 500)
        dispatcher.dropBacklogBeyond(TmuxScrollDispatcher.maxMomentumEvents)
        XCTAssertEqual(dispatcher.takeAll(maxEvents: 1000), TmuxScrollDispatcher.maxMomentumEvents)
        XCTAssertEqual(dispatcher.pendingEvents, 0)
    }

    // MARK: - transport decisions (terminal_tmux_touch_scroll_test.dart logic subset)

    func testMobileTouchScrollPrefersSidebandUntilFallbackReady() {
        let now = Date(timeIntervalSince1970: 1_000)
        let coordinator = TmuxTouchScrollCoordinator(mode: .auto, prefix: nil, lineHeight: 14)
        // 96px at tick 18 = 5 lines, capped by the key-scroll batch rule.
        let decision = coordinator.drag(deltaY: 96, environment: env(), now: now)
        XCTAssertEqual(decision.transport, .sideband)
        XCTAssertEqual(decision.steps, 5)
        XCTAssertTrue(decision.scrollUp)
        XCTAssertTrue(coordinator.copyModeActive)
    }

    func testTouchScrollFallsBackToKeyScrollWhenSidebandFails() {
        let now = Date(timeIntervalSince1970: 1_000)
        let coordinator = TmuxTouchScrollCoordinator(mode: .auto, prefix: "ctrl+a", lineHeight: 14)
        coordinator.drag(deltaY: 96, environment: env(), now: now)
        coordinator.recordSidebandResult(success: false, now: now)
        XCTAssertTrue(coordinator.sidebandFallbackReady(now: now))
        let decision = coordinator.drag(deltaY: 96, environment: env(), now: now)
        XCTAssertEqual(decision.transport, .keyScroll)
        XCTAssertEqual(decision.steps, 5)
        XCTAssertEqual(decision.enterCopyModeSequence, "\u{01}[")
    }

    func testSidebandRetryAfterCooldownUsesSidebandAgain() {
        let now = Date(timeIntervalSince1970: 1_000)
        let coordinator = TmuxTouchScrollCoordinator(mode: .auto, prefix: "ctrl+a", lineHeight: 14)
        coordinator.recordSidebandResult(success: false, now: now)
        // During cooldown no sideband attempt is made (no hammering a failed shell).
        XCTAssertEqual(
            coordinator.drag(deltaY: 96, environment: env(), now: now).transport, .keyScroll)
        let later = now.addingTimeInterval(0.8)
        XCTAssertFalse(coordinator.sidebandFallbackReady(now: later))
        XCTAssertEqual(
            coordinator.drag(deltaY: 96, environment: env(), now: later).transport, .sideband)
    }

    func testSidebandScrollWorksWithoutConfiguredPrefix() {
        let coordinator = TmuxTouchScrollCoordinator(mode: .sideband, prefix: nil, lineHeight: 14)
        let decision = coordinator.drag(
            deltaY: 36, environment: env(hasTmuxPrefix: false),
            now: Date(timeIntervalSince1970: 50))
        XCTAssertEqual(decision.transport, .sideband)
        XCTAssertEqual(decision.steps, 2)
    }

    func testKeyScrollRequiresPrefixAndCopyModeForDownward() {
        let now = Date(timeIntervalSince1970: 10)
        let noPrefix = TmuxTouchScrollCoordinator(mode: .keyScroll, prefix: nil, lineHeight: 14)
        XCTAssertEqual(
            noPrefix.drag(deltaY: 36, environment: env(hasTmuxPrefix: false), now: now),
            .ignored)
        let keys = TmuxTouchScrollCoordinator(mode: .keyScroll, prefix: nil, lineHeight: 14)
        // Downward before copy-mode was entered sends nothing.
        XCTAssertEqual(keys.drag(deltaY: -36, environment: env(), now: now), .ignored)
        let up = keys.drag(deltaY: 36, environment: env(), now: now)
        XCTAssertEqual(up.transport, .keyScroll)
        XCTAssertEqual(up.enterCopyModeSequence, "\u{02}[")
        XCTAssertTrue(keys.copyModeActive)
        let down = keys.drag(deltaY: -36, environment: env(), now: now)
        XCTAssertEqual(down.transport, .keyScroll)
        XCTAssertNil(down.enterCopyModeSequence)
    }

    func testScrollingBackToBottomLeavesCopyMode() {
        let now = Date(timeIntervalSince1970: 10)
        let coordinator = TmuxTouchScrollCoordinator(mode: .sideband, prefix: nil, lineHeight: 14)
        _ = coordinator.drag(deltaY: 36, environment: env(), now: now)
        XCTAssertTrue(coordinator.copyModeActive)
        XCTAssertTrue(coordinator.noteScrollPosition(0))
        XCTAssertFalse(coordinator.copyModeActive)
        XCTAssertFalse(coordinator.noteScrollPosition(0))
        _ = coordinator.drag(deltaY: 36, environment: env(), now: now)
        XCTAssertFalse(coordinator.noteScrollPosition(3))
        XCTAssertTrue(coordinator.copyModeActive)
    }

    func testManualPrefixChordBypassesCopyModeCleanup() {
        let now = Date(timeIntervalSince1970: 10)
        let coordinator = TmuxTouchScrollCoordinator(mode: .keyScroll, prefix: nil, lineHeight: 14)
        _ = coordinator.drag(deltaY: 36, environment: env(), now: now)
        XCTAssertTrue(coordinator.copyModeActive)
        // The user's own prefix chord (Ctrl-B then [) is a scroll sequence:
        // it must not trigger copy-mode cancellation.
        XCTAssertEqual(coordinator.userInput("\u{02}["), .passThrough)
        XCTAssertTrue(coordinator.copyModeActive)
        // Ordinary typing cancels copy-mode first, exactly once.
        XCTAssertEqual(coordinator.userInput("x"), .cancelCopyModeThenPass)
        XCTAssertFalse(coordinator.copyModeActive)
        XCTAssertEqual(coordinator.userInput("y"), .passThrough)
    }

    func testLocalEdgeScrollUsesSidebandOnlyAtEdge() {
        let now = Date(timeIntervalSince1970: 10)
        let coordinator = TmuxTouchScrollCoordinator(mode: .local, prefix: nil, lineHeight: 14)
        // Local scrollback can still move: the drag stays local.
        let local = coordinator.drag(
            deltaY: 96,
            environment: env(localAtEdge: false, localScrollbackLines: 40), now: now)
        XCTAssertEqual(local.transport, .local)
        // At the shallow edge the mobile auto path forwards to the sideband.
        let edge = TmuxTouchScrollCoordinator(mode: .auto, prefix: nil, lineHeight: 14)
        let remote = edge.drag(deltaY: 96, environment: env(localAtEdge: true), now: now)
        XCTAssertEqual(remote.transport, .sideband)
    }

    func testSelectionOwnsGestureAndClearsPendingScroll() {
        let now = Date(timeIntervalSince1970: 10)
        let coordinator = TmuxTouchScrollCoordinator(mode: .sideband, prefix: nil, lineHeight: 14)
        _ = coordinator.drag(deltaY: 10, environment: env(), now: now) // sub-tick, pending
        coordinator.selectionOwnsGesture = true
        XCTAssertEqual(coordinator.drag(deltaY: 96, environment: env(), now: now), .ignored)
        coordinator.selectionOwnsGesture = false
        // The pre-selection sub-tick travel was dropped, not replayed.
        XCTAssertEqual(coordinator.drag(deltaY: 10, environment: env(), now: now), .ignored)
        XCTAssertEqual(
            coordinator.drag(deltaY: 20, environment: env(), now: now).steps, 1)
    }

    func testNativeWheelRequiresMouseReporting() {
        let now = Date(timeIntervalSince1970: 10)
        let coordinator = TmuxTouchScrollCoordinator(mode: .nativeWheel, prefix: nil, lineHeight: 14)
        XCTAssertEqual(
            coordinator.drag(deltaY: 36, environment: env(mouseReportScroll: false), now: now),
            .ignored)
        let wheelCoordinator = TmuxTouchScrollCoordinator(
            mode: .nativeWheel, prefix: nil, lineHeight: 14)
        let wheel = wheelCoordinator.drag(
            deltaY: 36, environment: env(mouseReportScroll: true), now: now)
        XCTAssertEqual(wheel.transport, .nativeWheel)
        XCTAssertEqual(wheel.steps, 2)
    }

    func testDisabledAndDisconnectedTouchScrollSendsNothing() {
        let now = Date(timeIntervalSince1970: 10)
        let off = TmuxTouchScrollCoordinator(mode: .off, prefix: nil, lineHeight: 14)
        XCTAssertEqual(off.drag(deltaY: 96, environment: env(), now: now), .ignored)
        let disconnected = TmuxTouchScrollCoordinator(mode: .sideband, prefix: nil, lineHeight: 14)
        XCTAssertEqual(
            disconnected.drag(deltaY: 96, environment: env(connected: false), now: now),
            .ignored)
    }

    func testKeyScrollBatchCapsGrowWithBurstSize() {
        XCTAssertEqual(TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
            accumulatedDelta: 18, lineHeight: 14), 8)
        XCTAssertEqual(TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
            accumulatedDelta: 18 * 12, lineHeight: 14), 20)
        XCTAssertEqual(TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
            accumulatedDelta: 18 * 24, lineHeight: 14), 40)
        XCTAssertEqual(TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
            accumulatedDelta: 18 * 48, lineHeight: 14), 64)
        XCTAssertEqual(TmuxTouchScroll.keyScrollMaxEventsPerUpdate(
            accumulatedDelta: .nan, lineHeight: 14), 8)
    }

    func testAutoDecisionHelpersMatchDartRules() {
        XCTAssertFalse(TmuxTouchScroll.autoShouldUseNativeWheel(
            autoDetected: true, mouseReportScroll: false))
        XCTAssertTrue(TmuxTouchScroll.autoShouldUseNativeWheel(
            autoDetected: true, mouseReportScroll: true))
        XCTAssertTrue(TmuxTouchScroll.autoShouldUseSideband(
            autoDetected: true, isMobile: true, canUseSideband: true, fallbackReady: false))
        XCTAssertFalse(TmuxTouchScroll.autoShouldUseSideband(
            autoDetected: true, isMobile: true, canUseSideband: true, fallbackReady: true))
        XCTAssertTrue(TmuxTouchScroll.autoShouldUseKeyScroll(
            autoDetected: true, isMobile: true, canUseSideband: true,
            fallbackReady: true, mouseReportScroll: false))
        XCTAssertFalse(TmuxTouchScroll.autoShouldUseKeyScroll(
            autoDetected: true, isMobile: true, canUseSideband: true,
            fallbackReady: true, mouseReportScroll: true))
        XCTAssertTrue(TmuxTouchScroll.runtimeDetected(
            statusLineVisible: true, mouseModeActive: false, isMobile: true))
        XCTAssertFalse(TmuxTouchScroll.runtimeDetected(
            statusLineVisible: false, mouseModeActive: true, isMobile: true))
        XCTAssertTrue(TmuxTouchScroll.runtimeDetected(
            statusLineVisible: false, mouseModeActive: true, isMobile: false))
        XCTAssertTrue(TmuxTouchScroll.localScrollbackShouldAssistSideband(
            autoMode: true, canUseSideband: true, scrollExtent: 100, viewportExtent: 100))
        XCTAssertFalse(TmuxTouchScroll.localScrollbackShouldAssistSideband(
            autoMode: true, canUseSideband: true, scrollExtent: 300, viewportExtent: 100))
    }

    func testIsTmuxScrollSequenceClassification() {
        XCTAssertTrue(TmuxTouchScroll.isScrollSequence("\u{0b}\u{0b}", prefix: nil))
        XCTAssertTrue(TmuxTouchScroll.isScrollSequence("\u{02}[", prefix: nil))
        XCTAssertTrue(TmuxTouchScroll.isScrollSequence(
            "\u{02}:send-keys -X -N 4 scroll-up\r", prefix: nil))
        XCTAssertTrue(TmuxTouchScroll.isScrollSequence("send-keys -X -N 4 scroll-up\r", prefix: "ctrl+a"))
        XCTAssertTrue(TmuxTouchScroll.isScrollSequence("\u{1b}[A\u{1b}[A", prefix: nil))
        XCTAssertFalse(TmuxTouchScroll.isScrollSequence("ls\n", prefix: nil))
        XCTAssertFalse(TmuxTouchScroll.isScrollSequence("", prefix: nil))
    }

    func testGeneratingSidebandScrollCommands10000WithinBudget() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1",
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d (M114)")
        let context = TmuxStatusContext(
            sessionPrefix: "shinphony", windowIndex: "0", windowName: "[tmux]")
        var samples: [Double] = []
        var totalLength = 0
        for _ in 0..<20 {
            let start = Date()
            for step in 0..<500 {
                let command = TmuxSideband.scrollCommand(
                    currentTty: "/dev/ttys001", statusContext: context,
                    scrollUp: step.isMultiple(of: 2), steps: 3)
                totalLength += command?.count ?? 0
            }
            samples.append(Date().timeIntervalSince(start) * 1000)
        }
        XCTAssertGreaterThan(totalLength, 0)
        samples.sort()
        let p95 = samples[max(0, Int(Double(samples.count) * 0.95) - 1)]
        print(String(format: "PERF_BUDGET name=tmux-sideband-scroll-500 p95_ms=%.3f budget_ms=200", p95))
        XCTAssertLessThanOrEqual(p95, 200)
    }
}
