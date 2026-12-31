import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

final class FakeSeenMarker: NeedsYouSeenMarking {
    var seen: [String] = []
    var allSeenCount = 0
    func markSeen(_ conversationId: String) { seen.append(conversationId) }
    func markAllSeen() { allSeenCount += 1 }
}

final class FakeWarningHaptic: NeedsYouWarningHapticSink {
    var count = 0
    func warning() { count += 1 }
}

final class FakeAnnouncer: NeedsYouAccessibilityAnnouncer {
    var texts: [String] = []
    func announce(_ text: String) { texts.append(text) }
}

final class FakeHoldScheduler {
    private final class Handle: NeedsYouHoldCancellation { func cancel() {} }
    var intervals: [TimeInterval] = []
    var works: [() -> Void] = []
    func schedule(_ interval: TimeInterval, _ work: @escaping () -> Void) -> NeedsYouHoldCancellation {
        intervals.append(interval)
        works.append(work)
        return Handle()
    }
    func fireLast() { works.last?() }
}

@MainActor
final class NeedsYouCapsuleUIKitTests: XCTestCase {
    private static let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func entry(_ id: String, agent: String? = "claude", title: String = "fix tap routing", message: String? = "Which branch?", sinceOffset: TimeInterval = 0) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(id: id, title: title, mux: "hc", directory: "/Users/me/repos/Shinphony", agent: agent, state: .question, stateSource: .hook, since: Self.now.addingTimeInterval(sinceOffset), message: message),
            hostId: "s1", hostName: "Mac mini"
        )
    }

    private func makeController(theme: ShinTheme = .shinphonyDark, reduceMotion: Bool = false, seen: FakeSeenMarker = FakeSeenMarker(), haptic: FakeWarningHaptic = FakeWarningHaptic(), announcer: FakeAnnouncer = FakeAnnouncer(), scheduler: FakeHoldScheduler = FakeHoldScheduler(), onOpen: ((String) -> Void)? = nil, onOpenList: (() -> Void)? = nil) -> (NeedsYouCapsuleViewController, FakeSeenMarker, FakeWarningHaptic, FakeAnnouncer, FakeHoldScheduler) {
        let vc = NeedsYouCapsuleViewController(theme: theme, seenMarker: seen, onOpen: onOpen, onOpenList: onOpenList, hapticSink: haptic, announcer: announcer, scheduler: scheduler.schedule, reduceMotionProvider: { reduceMotion })
        _ = HostRender.host(vc, size: CGSize(width: 393, height: 700), theme: theme.isDark ? .dark : .light)
        return (vc, seen, haptic, announcer, scheduler)
    }

    func testSingleTapOpensSessionAndMarksSeen() {
        var opened: [String] = []
        var listOpened = 0
        let (vc, seen, _, _, _) = makeController(onOpen: { opened.append($0) }, onOpenList: { listOpened += 1 })
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        XCTAssertTrue(vc.isCapsuleVisible)
        vc.handleCapsuleTap()
        XCTAssertEqual(opened, ["c_a"])
        XCTAssertEqual(listOpened, 0)
        XCTAssertEqual(seen.seen, ["c_a"])
        XCTAssertEqual(seen.allSeenCount, 0)
        XCTAssertFalse(vc.isCapsuleVisible)
    }

    /// NR-98d: a finger tap on the capsule (a plain UIControl) sends touchUpInside, not primaryActionTriggered; on the
    /// simulator the tap did nothing and the capsule just timed out.
    func testAFingerTapOnTheCapsuleOpensTheSession() {
        var opened: [String] = []
        let (vc, _, _, _, _) = makeController(onOpen: { opened.append($0) })
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        vc.capsuleView.sendActions(for: .touchUpInside)
        XCTAssertEqual(opened, ["c_a"])
        XCTAssertFalse(vc.isCapsuleVisible)
    }

    func testMultipleTapOpensListAndMarksAllSeen() {
        var opened: [String] = []
        var listOpened = 0
        let (vc, seen, _, _, _) = makeController(onOpen: { opened.append($0) }, onOpenList: { listOpened += 1 })
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a", sinceOffset: 60), entry("c_b", agent: "pi")]), animated: false)
        vc.handleCapsuleTap()
        XCTAssertEqual(opened, [])
        XCTAssertEqual(listOpened, 1)
        XCTAssertEqual(seen.allSeenCount, 1)
        XCTAssertEqual(seen.seen, [])
        XCTAssertFalse(vc.isCapsuleVisible)
    }

    func testAutoHideAfterSixSecondsOnInjectedClock() {
        let (vc, _, _, _, scheduler) = makeController()
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        XCTAssertEqual(scheduler.intervals, [6])
        XCTAssertTrue(vc.isCapsuleVisible)
        scheduler.fireLast()
        XCTAssertFalse(vc.isCapsuleVisible)
    }

    func testNewerAnnouncementReplacesCurrentInPlace() {
        let (vc, _, _, _, _) = makeController()
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        vc.show(NeedsYouAnnouncement(pending: [entry("c_b", agent: "codex", title: "merge the site branch", message: "Ship it?", sinceOffset: 30)]), animated: false)
        XCTAssertTrue(vc.isCapsuleVisible)
        XCTAssertEqual(vc.currentAnnouncement?.newest.id, "c_b")
        XCTAssertEqual(vc.capsuleView.headlineLabel.text, "merge the site branch · Needs you")
        XCTAssertEqual(vc.capsuleView.messageLabel.text, "Ship it?")
        XCTAssertEqual(vc.view.subviews.filter { $0 === vc.capsuleView }.count, 1)
    }

    func testReplaceWithSameDoesNotHapticAgainButNewerDoesOnce() {
        let (vc, _, haptic, _, _) = makeController()
        let a = NeedsYouAnnouncement(pending: [entry("c_a")])
        vc.show(a, animated: false)
        XCTAssertEqual(haptic.count, 1)
        vc.show(a, animated: false)
        XCTAssertEqual(haptic.count, 1, "replace-with-same must not haptic again")
        vc.show(NeedsYouAnnouncement(pending: [entry("c_b", agent: "pi", title: "second", sinceOffset: 10)]), animated: false)
        XCTAssertEqual(haptic.count, 2, "a newer announcement haptics once more")
    }

    func testSwipeUpDismissesWithoutOpeningOrMarkingSeen() {
        var opened: [String] = []
        let (vc, seen, _, _, _) = makeController(onOpen: { opened.append($0) })
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        XCTAssertTrue(vc.capsuleView.gestureRecognizers?.contains { $0 is UIPanGestureRecognizer } == true)
        vc.dismissBySwipeUp()
        XCTAssertFalse(vc.isCapsuleVisible)
        XCTAssertEqual(opened, [])
        XCTAssertEqual(seen.seen, [])
        XCTAssertEqual(seen.allSeenCount, 0)
    }

    func testAccessibilityAnnouncementEqualsSpokenAndButtonLabelAndHint() {
        let (vc, _, _, announcer, _) = makeController()
        let announcement = NeedsYouAnnouncement(pending: [entry("c_a")])
        vc.show(announcement, animated: false)
        let presentation = NeedsYouCapsulePresentation.make(announcement)
        XCTAssertEqual(announcer.texts, [presentation.accessibilityLabel])
        XCTAssertEqual(vc.capsuleView.accessibilityLabel, presentation.accessibilityLabel)
        XCTAssertTrue(presentation.accessibilityLabel.hasPrefix("fix tap routing · Needs you"))
        XCTAssertEqual(vc.capsuleView.accessibilityTraits, [.button])
        XCTAssertFalse((vc.capsuleView.accessibilityHint ?? "").isEmpty)
        XCTAssertTrue(vc.capsuleView.isAccessibilityElement)
    }

    func testReduceMotionSelectsFadePathSpringOtherwise() {
        let spring = makeController(reduceMotion: false).0
        spring.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        XCTAssertEqual(spring.lastEntranceKind, .spring)
        let fade = makeController(reduceMotion: true).0
        fade.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        XCTAssertEqual(fade.lastEntranceKind, .fade)
    }

    func testThemeTokenColoursInDarkAndLight() {
        for theme in [ShinTheme.shinphonyDark, ShinTheme.solarizedLight] {
            let (vc, _, _, _, _) = makeController(theme: theme)
            vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
            vc.view.layoutIfNeeded()
            let capsule = vc.capsuleView
            // R3a: the shared glass capsule (opaque fallback = raised fill).
            XCTAssertTrue(capsule.surface.isDescendant(of: capsule))
            if capsule.surface.isOpaqueFallback {
                XCTAssertTrue(colorEqual(capsule.surface.glassView.contentView.backgroundColor, theme.raised.uiColor),
                              theme.isDark ? "dark bg" : "light bg")
            }
            XCTAssertTrue(colorEqual(capsule.headlineLabel.textColor, theme.text.uiColor))
            XCTAssertTrue(colorEqual(capsule.messageLabel.textColor, theme.textSecondary.uiColor))
            XCTAssertTrue(colorEqual(capsule.markLabel.textColor, theme.text.uiColor))
            XCTAssertEqual(capsule.markView.layer.cornerRadius, 11, accuracy: 0.001)
            XCTAssertEqual(capsule.markView.bounds.width, 22, accuracy: 0.001)
            XCTAssertGreaterThan(capsule.markView.layer.borderWidth, 0)
            XCTAssertTrue(cgEqual(capsule.markView.layer.borderColor, theme.border.uiColor.cgColor))
            XCTAssertEqual(ShinGlass.effectiveCornerRadius(of: capsule.surface.glassView), capsule.bounds.height / 2, accuracy: 0.5)
        }
    }

    func testCapsuleCornerRadiusAndShadowPathFitBoundsAfterLayout() {
        let (vc, _, _, _, _) = makeController()
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        vc.view.layoutIfNeeded()
        let capsule = vc.capsuleView
        XCTAssertGreaterThan(capsule.bounds.height, 0)
        let surface = capsule.surface
        XCTAssertEqual(surface.frame, capsule.bounds)
        XCTAssertEqual(ShinGlass.effectiveCornerRadius(of: surface.glassView), capsule.bounds.height / 2, accuracy: 0.5)
        if surface.isOpaqueFallback { XCTAssertEqual(surface.glassView.layer.cornerCurve, .continuous) }
        XCTAssertFalse(surface.isUserInteractionEnabled, "taps reach the capsule control")
        if surface.isOpaqueFallback, let shadowPath = surface.layer.shadowPath {
            let box = shadowPath.boundingBox
            XCTAssertEqual(box.origin.x, capsule.bounds.origin.x, accuracy: 0.001)
            XCTAssertEqual(box.origin.y, capsule.bounds.origin.y, accuracy: 0.001)
            XCTAssertEqual(box.width, capsule.bounds.width, accuracy: 0.001)
            XCTAssertEqual(box.height, capsule.bounds.height, accuracy: 0.001)
        }
        XCTAssertEqual(capsule.markView.layer.cornerRadius, capsule.markView.bounds.width / 2, accuracy: 0.001)
        XCTAssertEqual(capsule.markView.bounds.width, capsule.markView.bounds.height, accuracy: 0.001)
    }

    func testObservePassesForegroundIdThroughToWatcher() {
        let (vc, _, _, _, _) = makeController()
        _ = vc.observe([])
        let e = entry("c_a")
        let suppressed = vc.observe([e], foregroundId: "c_a")
        XCTAssertNil(suppressed)
        XCTAssertFalse(vc.isCapsuleVisible)
        let shown = vc.observe([entry("c_b", agent: "codex", title: "other", sinceOffset: 5)], foregroundId: "c_a")
        XCTAssertNotNil(shown)
        XCTAssertTrue(vc.isCapsuleVisible)
        XCTAssertEqual(vc.currentAnnouncement?.newest.id, "c_b")
    }

    func testCapsuleShowsAgentHeadlineAndMessageOneLineEach() {
        let (vc, _, _, _, _) = makeController()
        vc.show(NeedsYouAnnouncement(pending: [entry("c_a")]), animated: false)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.capsuleView.headlineLabel.text, "fix tap routing · Needs you")
        XCTAssertEqual(vc.capsuleView.headlineLabel.numberOfLines, 1)
        XCTAssertEqual(vc.capsuleView.messageLabel.numberOfLines, 1)
        XCTAssertGreaterThanOrEqual(vc.capsuleView.bounds.height, 44)
        XCTAssertLessThanOrEqual(vc.capsuleView.bounds.width, 360 + 0.001)
    }

    func testPerfShowingCapsuleFirstLayoutWithin8ms() throws {
        try perfBudgetGate()
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<5 {
            let (vc, _, _, _, _) = makeController()
            let start = Date()
            vc.show(NeedsYouAnnouncement(pending: [entry("c_a", title: "a fairly long session title for layout")]), animated: false)
            vc.view.layoutIfNeeded()
            best = min(best, Date().timeIntervalSince(start) * 1000)
        }
        print(String(format: "PERF_BUDGET name=capsule-show-first-layout best_ms=%.3f budget_ms=8", best))
        XCTAssertLessThanOrEqual(best, 8)
    }

    private func colorEqual(_ a: UIColor?, _ b: UIColor?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        var lr: CGFloat = 0, lg: CGFloat = 0, lb: CGFloat = 0, la: CGFloat = 0
        var rr: CGFloat = 0, rg: CGFloat = 0, rb: CGFloat = 0, la2: CGFloat = 0
        guard a.getRed(&lr, green: &lg, blue: &lb, alpha: &la), b.getRed(&rr, green: &rg, blue: &rb, alpha: &la2) else { return false }
        return abs(lr - rr) < 0.001 && abs(lg - rg) < 0.001 && abs(lb - rb) < 0.001 && abs(la - la2) < 0.001
    }

    private func cgEqual(_ a: CGColor?, _ b: CGColor?) -> Bool {
        guard let a, let b else { return a == nil && b == nil }
        return a == b
    }
}

private func perfBudgetGate() throws {
#if os(macOS) || targetEnvironment(macCatalyst)
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
#endif
}
#endif
