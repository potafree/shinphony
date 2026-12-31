import Foundation
import XCTest
@testable import ShinPlatform

private actor RecordingNotifier: BackgroundKeepAliveNotifying {
    private(set) var shown: [(title: String, body: String)] = []
    private(set) var clears = 0

    func showBackgroundExpiryWarning(title: String, body: String) async {
        shown.append((title, body))
    }

    func clearBackgroundExpiryWarning() async {
        clears += 1
    }
}

private actor RecordingSleeper: BackgroundKeepAliveSleeping {
    private(set) var requests: [TimeInterval] = []

    func sleep(seconds: TimeInterval) async {
        requests.append(seconds)
    }
}

final class BackgroundKeepAliveCoordinatorTests: XCTestCase {
    private func session(_ id: String, pinned: Bool = false, at seconds: TimeInterval) -> BackgroundKeepAliveSession {
        BackgroundKeepAliveSession(id: id, isPinned: pinned, lastActiveAt: Date(timeIntervalSince1970: seconds))
    }

    private func makeCoordinator() -> (BackgroundKeepAliveCoordinator, RecordingNotifier, RecordingSleeper) {
        let notifier = RecordingNotifier()
        let sleeper = RecordingSleeper()
        let coordinator = BackgroundKeepAliveCoordinator(notifier: notifier, sleeper: sleeper)
        return (coordinator, notifier, sleeper)
    }

    func testMostRecentScopeSelectsTheLatestSession() {
        let sessions = [session("old", at: 10), session("new", at: 30), session("middle", at: 20)]
        XCTAssertEqual(BackgroundKeepAliveScope.mostRecent.selected(from: sessions).map(\.id), ["new"])
    }

    func testPinnedScopeSelectsOnlyPinnedSessions() {
        let sessions = [session("a", pinned: true, at: 10), session("b", at: 20), session("c", pinned: true, at: 5)]
        XCTAssertEqual(BackgroundKeepAliveScope.pinned.selected(from: sessions).map(\.id), ["a", "c"])
    }

    func testAllScopeSelectsEverySessionInOrder() {
        let sessions = [session("a", at: 10), session("b", pinned: true, at: 20)]
        XCTAssertEqual(BackgroundKeepAliveScope.all.selected(from: sessions).map(\.id), ["a", "b"])
    }

    /// #979 PW-C2: the coordinator records the selection and owns no background task; the session registry is
    /// the app's only `beginBackgroundTask` caller.
    func testEnterBackgroundRecordsTheSelectionWithoutABackgroundTask() async {
        let (coordinator, _, _) = makeCoordinator()
        let ids = await coordinator.enterBackground(
            sessions: [session("a", at: 1), session("b", at: 2)],
            policy: BackgroundKeepAlivePolicy(scope: .mostRecent))

        XCTAssertEqual(ids, ["b"])
        let selected = await coordinator.selectedSessionIDs
        XCTAssertEqual(selected, ["b"])
        let backgrounded = await coordinator.isBackgrounded
        XCTAssertTrue(backgrounded)
    }

    func testEmptySelectionStartsNoBackgroundPeriod() async {
        let (coordinator, _, sleeper) = makeCoordinator()
        let ids = await coordinator.enterBackground(
            sessions: [], policy: BackgroundKeepAlivePolicy(scope: .all, notificationsEnabled: true))

        XCTAssertEqual(ids, [])
        let requests = await sleeper.requests
        XCTAssertEqual(requests, [], "no sessions to keep alive, no countdown")
        let backgrounded = await coordinator.isBackgrounded
        XCTAssertFalse(backgrounded)
    }

    func testOutputPolicyIsRecorded() async {
        let (coordinator, _, _) = makeCoordinator()
        _ = await coordinator.enterBackground(
            sessions: [session("a", at: 1)],
            policy: BackgroundKeepAlivePolicy(scope: .all, output: .discard))

        let output = await coordinator.outputPolicy
        XCTAssertEqual(output, .discard)
    }

    func testNotificationsDisabledDoesNotWarn() async {
        let (coordinator, notifier, sleeper) = makeCoordinator()
        _ = await coordinator.enterBackground(
            sessions: [session("a", at: 1)],
            policy: BackgroundKeepAlivePolicy(scope: .all, notificationsEnabled: false))
        await coordinator.waitForPendingWarning()

        let shown = await notifier.shown
        XCTAssertEqual(shown.count, 0)
        let requests = await sleeper.requests
        XCTAssertEqual(requests, [], "no countdown without notifications")
        let due = await coordinator.expiryWarningBecameDue()
        XCTAssertFalse(due)
    }

    func testWarningFiresOnceBeforeExpiry() async {
        let (coordinator, notifier, sleeper) = makeCoordinator()
        _ = await coordinator.enterBackground(
            sessions: [session("a", at: 1)],
            policy: BackgroundKeepAlivePolicy(
                scope: .all, notificationsEnabled: true, graceDuration: 25, warningLeadTime: 10))
        await coordinator.waitForPendingWarning()

        let shown = await notifier.shown
        XCTAssertEqual(shown.count, 1)
        XCTAssertFalse(shown.first?.title.isEmpty ?? true)
        XCTAssertFalse(shown.first?.body.isEmpty ?? true)
        let requests = await sleeper.requests
        XCTAssertEqual(requests, [15], "the countdown ends the lead time before the grace deadline")
        let delivered = await coordinator.warningDelivered
        XCTAssertTrue(delivered)

        let second = await coordinator.expiryWarningBecameDue()
        XCTAssertFalse(second, "an already-delivered warning fires once")
        let after = await notifier.shown
        XCTAssertEqual(after.count, 1)
    }

    func testWarningClearsOnForegroundReturnAndCanFireAgain() async {
        let (coordinator, notifier, _) = makeCoordinator()
        let policy = BackgroundKeepAlivePolicy(scope: .all, notificationsEnabled: true, warningLeadTime: 5)
        _ = await coordinator.enterBackground(sessions: [session("a", at: 1)], policy: policy)
        await coordinator.waitForPendingWarning()
        await coordinator.leaveBackground()

        let clears = await notifier.clears
        XCTAssertEqual(clears, 1, "the warning notification is cleared on foreground return")
        let backgrounded = await coordinator.isBackgrounded
        XCTAssertFalse(backgrounded)

        _ = await coordinator.enterBackground(sessions: [session("a", at: 1)], policy: policy)
        await coordinator.waitForPendingWarning()
        let shown = await notifier.shown
        XCTAssertEqual(shown.count, 2, "the next background period warns again")
    }

    func testLeaveBackgroundWithoutAWarningStillClears() async {
        let (coordinator, notifier, _) = makeCoordinator()
        _ = await coordinator.enterBackground(
            sessions: [session("a", at: 1)],
            policy: BackgroundKeepAlivePolicy(scope: .all, notificationsEnabled: false))
        await coordinator.leaveBackground()

        let clears = await notifier.clears
        XCTAssertEqual(clears, 1)
        let shown = await notifier.shown
        XCTAssertEqual(shown.count, 0)
    }

    /// M9: the old coordinator slept *for* the lead time (25 s), so the warning landed at t = 25 s, the same
    /// instant the registry disconnected. The warning is now scheduled from the registry's single deadline.
    func testWarningFiresLeadTimeBeforeSingleDeadline() async {
        let (coordinator, notifier, sleeper) = makeCoordinator()
        let policy = BackgroundKeepAlivePolicy(
            scope: .all, notificationsEnabled: true, graceDuration: 25, warningLeadTime: 10)
        XCTAssertEqual(policy.warningDelay, 15)
        let ids = await coordinator.beginGrace(keptSessionIDs: ["a", "b"], policy: policy)
        await coordinator.waitForPendingWarning()

        XCTAssertEqual(ids, ["a", "b"])
        let requests = await sleeper.requests
        XCTAssertEqual(requests, [15], "fires at t = 15 s, not t = 25 s")
        let shown = await notifier.shown
        XCTAssertEqual(shown.count, 1)
        XCTAssertEqual(BackgroundKeepAlivePolicy(graceDuration: 5, warningLeadTime: 10).warningDelay, 0)
        XCTAssertEqual(BackgroundKeepAlivePolicy().graceDuration, 25)
        XCTAssertEqual(BackgroundKeepAlivePolicy().warningLeadTime, 10)
    }

    func testGraceEndedBeforeTheWarningCancelsIt() async {
        let notifier = RecordingNotifier()
        let gate = GatedSleeper()
        let coordinator = BackgroundKeepAliveCoordinator(notifier: notifier, sleeper: gate)
        _ = await coordinator.beginGrace(
            keptSessionIDs: ["a"], policy: BackgroundKeepAlivePolicy(scope: .all, notificationsEnabled: true))
        await coordinator.graceEnded()
        await gate.open()
        await coordinator.waitForPendingWarning()

        let shown = await notifier.shown
        XCTAssertEqual(shown.count, 0, "a grace that already ended never warns")
        let due = await coordinator.expiryWarningBecameDue()
        XCTAssertFalse(due)
    }
}

/// A sleeper that blocks until `open()`.
private actor GatedSleeper: BackgroundKeepAliveSleeping {
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    func sleep(seconds: TimeInterval) async {
        if opened { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        opened = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}
