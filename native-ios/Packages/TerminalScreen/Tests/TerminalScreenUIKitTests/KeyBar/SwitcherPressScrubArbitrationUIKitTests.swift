#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class SwitcherPressScrubArbitrationUIKitTests: XCTestCase {
    @MainActor
    private final class VirtualClock {
        var now: TimeInterval = 100.0
        private var nextID = 0
        private var pending: [Int: (fireAt: TimeInterval, work: @MainActor () -> Void)] = [:]

        var pendingCount: Int { pending.count }

        func schedule(delay: TimeInterval, work: @escaping @MainActor () -> Void) -> () -> Void {
            let id = nextID
            nextID += 1
            pending[id] = (now + delay, work)
            return { [weak self] in self?.pending.removeValue(forKey: id) }
        }

        func advance(by delta: TimeInterval) {
            now += delta
            let due = pending.filter { $0.value.fireAt <= now }.sorted { $0.value.fireAt < $1.value.fireAt }
            for (id, entry) in due {
                guard pending.removeValue(forKey: id) != nil else { continue }
                entry.work()
            }
        }
    }

    private func makeButton(clock: VirtualClock) -> KeyBarSwitcherButton {
        let button = KeyBarSwitcherButton(theme: .appDark)
        button.scrubRecognizer.clock = { clock.now }
        button.scrubRecognizer.holdScheduler = { delay, work in clock.schedule(delay: delay, work: work) }
        return button
    }

    func testShortTapUnder180msAnd10ptFiresOnTapOnceWithZeroScrollDelay() throws {
        for pinned in [true, false] {
            let clock = VirtualClock()
            let page = try PageFixtures.page(
                theme: .appDark,
                keyBarActions: pinned ? TerminalAccessoryAction.defaultActions : ([.escape, .tab, .paste, .switcher] + TerminalAccessoryAction.defaultActions.dropFirst(4)),
                keyBarPinnedActions: pinned ? [.switcher, .voice, .enter] : [.attach, .voice, .enter])
            let button = makeButton(clock: clock)
            page.loadViewIfNeeded()
            page.keyBar.setSwitcherButton(button)
            PageFixtures.host(page, device: .iPhone, theme: .dark)

            var taps = 0
            var scrubs = 0
            button.onTap = { taps += 1 }
            button.onScrubBegan = { _ in scrubs += 1 }

            let start = CGPoint(x: 22, y: 22)
            button.scrubRecognizer.simulateTouchBegan(at: start, timestamp: clock.now)
            clock.advance(by: 0.12)
            button.scrubRecognizer.simulateTouchMoved(to: CGPoint(x: 24, y: 19), timestamp: clock.now)
            clock.advance(by: 0.059)
            button.scrubRecognizer.simulateTouchEnded(at: CGPoint(x: 24, y: 19), timestamp: clock.now)

            XCTAssertEqual(taps, 1, "pinned=\(pinned)")
            XCTAssertEqual(scrubs, 0, "pinned=\(pinned)")
            XCTAssertEqual(clock.pendingCount, 0)
            clock.advance(by: 1.0)
            XCTAssertEqual(scrubs, 0, "no delayed hold after tap")
        }
    }

    func testStationaryHold180msUnlocksScrubAndSuppressesTap() {
        let clock = VirtualClock()
        let button = makeButton(clock: clock)
        let recorder = ShinHapticsRecorder()
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        var taps = 0
        var began: [CGPoint] = []
        var ended: [CGPoint] = []
        button.onTap = { taps += 1 }
        button.onScrubBegan = { began.append($0) }
        button.onScrubEnded = { ended.append($0) }

        let start = CGPoint(x: 22, y: 22)
        button.scrubRecognizer.simulateTouchBegan(at: start, timestamp: clock.now)
        XCTAssertEqual(recorder.prepareCount, 1)
        clock.advance(by: 0.179)
        XCTAssertTrue(began.isEmpty)
        clock.advance(by: 0.002)
        XCTAssertEqual(began.count, 1)
        XCTAssertEqual(taps, 0)
        button.scrubRecognizer.simulateTouchEnded(at: start, timestamp: clock.now)
        XCTAssertEqual(ended.count, 1)
        XCTAssertEqual(taps, 0)
    }

    func testFastUpwardConeDrag10ptBefore180msUnlocksScrubAndCancelsHoldWorkItem() {
        let clock = VirtualClock()
        let button = makeButton(clock: clock)

        var taps = 0
        var began = 0
        var changed: [CGPoint] = []
        button.onTap = { taps += 1 }
        button.onScrubBegan = { _ in began += 1 }
        button.onScrubChanged = { changed.append($0) }

        let start = CGPoint(x: 22, y: 22)
        button.scrubRecognizer.simulateTouchBegan(at: start, timestamp: clock.now)
        clock.advance(by: 0.04)
        button.scrubRecognizer.simulateTouchMoved(to: CGPoint(x: 19, y: 10), timestamp: clock.now) // up=12, dx=-3 (12 >= 1.25*3)
        XCTAssertEqual(began, 1)
        XCTAssertEqual(clock.pendingCount, 0, "hold work item cancelled immediately on upward drag unlock")

        clock.advance(by: 0.25)
        XCTAssertEqual(began, 1, "no second unlock when 180ms passes")
        button.scrubRecognizer.simulateTouchMoved(to: CGPoint(x: 15, y: -90), timestamp: clock.now)
        XCTAssertEqual(changed.count, 1)
        XCTAssertEqual(taps, 0)
    }

    func testHorizontalDragInScrollViewFailsScrubAt6ptAndLetsKeyBarScroll() throws {
        let clock = VirtualClock()
        let page = try PageFixtures.page(
            theme: .appDark,
            keyBarActions: [.escape, .tab, .paste, .switcher] + TerminalAccessoryAction.defaultActions.dropFirst(4),
            keyBarPinnedActions: [.attach, .voice, .enter])
        let button = makeButton(clock: clock)
        page.loadViewIfNeeded()
        page.keyBar.setSwitcherButton(button)
        PageFixtures.host(page, device: .iPhone, theme: .dark)

        XCTAssertTrue(button.isDescendant(of: page.keyBar.scrollView))
        XCTAssertTrue(button.scrubRecognizer.gestureRecognizer(
            button.scrubRecognizer, shouldBeRequiredToFailBy: page.keyBar.scrollView.panGestureRecognizer))
        XCTAssertTrue(page.keyBar.scrollView.touchesShouldCancel(in: button))

        var taps = 0
        var scrubs = 0
        button.onTap = { taps += 1 }
        button.onScrubBegan = { _ in scrubs += 1 }

        let start = CGPoint(x: 22, y: 22)
        button.scrubRecognizer.simulateTouchBegan(at: start, timestamp: clock.now)
        clock.advance(by: 0.03)
        // Horizontal drag >= 6 pt (abs(dx) >= abs(dy)) immediately fails scrub and cancels hold.
        button.scrubRecognizer.simulateTouchMoved(to: CGPoint(x: 15, y: 20), timestamp: clock.now)
        XCTAssertTrue(button.scrubRecognizer.didFailInCurrentStroke)
        XCTAssertEqual(clock.pendingCount, 0)
        // Returning to origin and ending cannot resurrect tap or scrub.
        clock.advance(by: 0.03)
        button.scrubRecognizer.simulateTouchMoved(to: start, timestamp: clock.now)
        button.scrubRecognizer.simulateTouchEnded(at: start, timestamp: clock.now)
        clock.advance(by: 0.5)
        XCTAssertEqual(taps, 0)
        XCTAssertEqual(scrubs, 0)
    }

    func testUnlockedScrubBlocksScrollViewPanAndTracksAcrossWindowBounds() throws {
        let clock = VirtualClock()
        let page = try PageFixtures.page(
            theme: .appDark,
            keyBarActions: [.escape, .tab, .paste, .switcher] + TerminalAccessoryAction.defaultActions.dropFirst(4),
            keyBarPinnedActions: [.attach, .voice, .enter])
        let button = makeButton(clock: clock)
        page.loadViewIfNeeded()
        page.keyBar.setSwitcherButton(button)
        PageFixtures.host(page, device: .iPhone, theme: .dark)

        var began = 0
        var changed: [CGPoint] = []
        var ended = 0
        button.onScrubBegan = { _ in began += 1 }
        button.onScrubChanged = { changed.append($0) }
        button.onScrubEnded = { _ in ended += 1 }

        button.scrubRecognizer.simulateTouchBegan(at: CGPoint(x: 22, y: 22), timestamp: clock.now)
        button.scrubRecognizer.simulateTouchMoved(to: CGPoint(x: 22, y: 10), timestamp: clock.now)
        XCTAssertEqual(began, 1)
        // Diagonal glide far outside button into canvas space keeps tracking.
        button.scrubRecognizer.simulateTouchMoved(to: CGPoint(x: -45, y: -140), timestamp: clock.now)
        button.scrubRecognizer.simulateTouchEnded(at: CGPoint(x: -45, y: -140), timestamp: clock.now)
        XCTAssertEqual(changed.count, 1)
        XCTAssertEqual(ended, 1)
        XCTAssertEqual(page.keyBar.scrollView.contentOffset.x, 0)

        // When moved back to Pinned Right, pan failure dependency is NOT active.
        page.apply(keyBarSnapshot: .defaults)
        PageFixtures.settle(page.view)
        XCTAssertFalse(button.scrubRecognizer.gestureRecognizer(
            button.scrubRecognizer, shouldBeRequiredToFailBy: page.keyBar.scrollView.panGestureRecognizer))
    }

    func testAX3LargeContentViewerExclusionVoiceBusyAndMultitouchCancelScrub() throws {
        let clock = VirtualClock()
        let page = try PageFixtures.page(theme: .appDark)
        let button = makeButton(clock: clock)
        page.loadViewIfNeeded()
        page.keyBar.setSwitcherButton(button)
        PageFixtures.host(page, device: .iPhone, theme: .dark, category: .accessibilityExtraExtraExtraLarge)

        XCTAssertFalse(button.showsLargeContentViewer)
        let viewer = try XCTUnwrap(page.keyBar.interactions.compactMap { $0 as? UILargeContentViewerInteraction }.first)
        XCTAssertTrue(button.scrubRecognizer.gestureRecognizer(
            button.scrubRecognizer, shouldBeRequiredToFailBy: viewer.gestureRecognizerForExclusionRelationship))

        var cancels = 0
        button.onScrubCancelled = { cancels += 1 }

        // 1. Multi-touch cancels active scrub cleanly.
        button.scrubRecognizer.simulateTouchBegan(at: CGPoint(x: 22, y: 22), timestamp: clock.now)
        clock.advance(by: 0.20)
        button.scrubRecognizer.simulateSecondTouch()
        XCTAssertEqual(cancels, 1)
        XCTAssertEqual(clock.pendingCount, 0)

        // 2. Voice busy cancels active scrub and blocks new start.
        var voiceBusy = false
        button.canBeginInteraction = { !voiceBusy }
        button.scrubRecognizer.simulateTouchBegan(at: CGPoint(x: 22, y: 22), timestamp: clock.now)
        clock.advance(by: 0.20)
        voiceBusy = true
        button.cancelInteraction()
        XCTAssertEqual(cancels, 2)

        var tapsWhileBusy = 0
        button.onTap = { tapsWhileBusy += 1 }
        button.scrubRecognizer.simulateTouchBegan(at: CGPoint(x: 22, y: 22), timestamp: clock.now)
        button.scrubRecognizer.simulateTouchEnded(at: CGPoint(x: 22, y: 22), timestamp: clock.now)
        XCTAssertEqual(tapsWhileBusy, 0)

        // 3. Cancellation storm leaves 0 pending work.
        voiceBusy = false
        for _ in 0..<100 {
            button.scrubRecognizer.simulateTouchBegan(at: CGPoint(x: 22, y: 22), timestamp: clock.now)
            button.cancelInteraction()
        }
        XCTAssertEqual(clock.pendingCount, 0)
        clock.advance(by: 60)
        XCTAssertEqual(cancels, 2)
    }

    func testAccessibilityActivationAndCustomActionsDoNotRequireDrag() throws {
        let button = KeyBarSwitcherButton(theme: .appDark)
        var taps = 0
        var prev = 0
        var all = 0
        button.onTap = { taps += 1 }
        button.onPreviousSessionAction = { prev += 1 }
        button.onAllSessionsAction = { all += 1 }

        XCTAssertTrue(button.accessibilityActivate())
        XCTAssertEqual(taps, 1)

        let actions = try XCTUnwrap(button.accessibilityCustomActions)
        XCTAssertEqual(actions.count, 2)
        for action in actions {
            _ = action.actionHandler?(action)
        }
        XCTAssertEqual(prev, 1)
        XCTAssertEqual(all, 1)
    }
}
#endif
