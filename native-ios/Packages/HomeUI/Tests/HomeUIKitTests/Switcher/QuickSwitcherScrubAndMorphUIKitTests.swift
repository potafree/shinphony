#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinKit
import ShinModels
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class QuickSwitcherScrubAndMorphUIKitTests: XCTestCase {
    private final class TestPowerSource: PowerStateSource, @unchecked Sendable {
        private let lock = NSLock()
        private var value = PowerStateSnapshot.nominal
        private var handler: (@Sendable (PowerStateSnapshot) -> Void)?
        var current: PowerStateSnapshot { lock.withLock { value } }
        func observe(_ handler: @escaping @Sendable (PowerStateSnapshot) -> Void) -> @Sendable () -> Void {
            lock.withLock { self.handler = handler }
            return { [weak self] in self?.lock.withLock { self?.handler = nil } }
        }
        func set(_ value: PowerStateSnapshot) {
            let cb = lock.withLock { self.value = value; return handler }
            cb?(value)
        }
    }

    private func fixture(count: Int = 4) -> (HerdrTreeStore, [OpenSession]) {
        let store = HerdrTreeStore()
        let sessions = (0..<count).map { index in
            OpenSession(id: "s\(index)", serverID: "srv", title: "Session \(index)", status: .connected)
        }
        return (store, sessions)
    }

    private func makeProjection(_ tabs: [OpenSession], store: HerdrTreeStore, latch: inout SessionWorkingSetLatch,
                                current: String = "s0", previous: String? = "s1") -> QuickSwitcherRailProjection {
        .build(openSessions: tabs, currentID: current, previousID: previous, treeStore: store,
               latch: &latch, needsYouIDs: [])
    }

    private func hostRail(_ rail: QuickSwitcherRailOverlayController, size: CGSize = CGSize(width: 393, height: 852),
                          theme: HostRender.Theme = .dark, category: UIContentSizeCategory = .large,
                          rtl: Bool = false) -> UIViewController {
        let root = UIViewController()
        root.view.backgroundColor = theme == .dark ? ShinTheme.appDark.terminal.background.uiColor : ShinTheme.appLight.terminal.background.uiColor
        if rtl { root.view.semanticContentAttribute = .forceRightToLeft }
        rail.attach(to: root, host: root.view)
        HostRender.host(root, size: size, theme: theme, contentSizeCategory: category)
        root.view.layoutIfNeeded()
        return root
    }

    func testButtonAnchoredMorphKeepsAnchorPointCenteredAndGlassAncestorsAlphaOne() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture(count: 4)
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch))
        let root = hostRail(rail)

        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.reduceMotionOverrideForTesting = false
        rail.reveal(from: anchor, animated: false)
        root.view.layoutIfNeeded()
        let settledFrame = rail.glassView.frame

        for p: CGFloat in [0, 0.25, 0.5, 1.0] {
            rail.applyProgress(p)
            XCTAssertEqual(rail.glassView.layer.anchorPoint, CGPoint(x: 0.5, y: 0.5))
            XCTAssertEqual(rail.view.alpha, 1)
            XCTAssertEqual(rail.glassView.alpha, 1)
            XCTAssertEqual(rail.glassView.layer.shadowOpacity, 0)
        }
        XCTAssertEqual(rail.glassView.transform, .identity)
        XCTAssertEqual(rail.glassView.frame.origin.x, settledFrame.origin.x, accuracy: 0.5)
        XCTAssertEqual(rail.glassView.frame.origin.y, settledFrame.origin.y, accuracy: 0.5)
        XCTAssertEqual(rail.glassView.frame.size.width, settledFrame.size.width, accuracy: 0.5)
        XCTAssertEqual(rail.glassView.frame.size.height, settledFrame.size.height, accuracy: 0.5)

        // Reduce Motion skips pivot transform completely.
        rail.reduceMotionOverrideForTesting = true
        rail.applyProgress(0.25)
        XCTAssertEqual(rail.glassView.transform, .identity)
    }

    func testKeyBarOpenPlacesPreviousSlotNearestThumbInBothTapAndScrubWhileAnchoredKeepsPinFirst() throws {
        let (store, tabs) = fixture(count: 5)
        var latch = SessionWorkingSetLatch()
        let proj = makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s2")
        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)

        // 1. Anchored programmatic open keeps original order (s1 first at top).
        let anchoredRail = QuickSwitcherRailOverlayController(theme: .appDark)
        anchoredRail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        anchoredRail.update(projection: proj)
        _ = hostRail(anchoredRail)
        anchoredRail.reveal(animated: false)
        let anchoredS1 = try XCTUnwrap(anchoredRail.slotFrames["s1"])
        let anchoredS2 = try XCTUnwrap(anchoredRail.slotFrames["s2"])
        XCTAssertLessThan(anchoredS1.minY, anchoredS2.minY, "anchored reveal keeps original order")

        // 2. Button Tap puts Previous ("s2") closest to bottom (max minY).
        let tapRail = QuickSwitcherRailOverlayController(theme: .appDark)
        tapRail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        tapRail.update(projection: proj)
        _ = hostRail(tapRail)
        tapRail.reveal(from: anchor, animated: false)
        let tapMaxY = try XCTUnwrap(tapRail.slotFrames.values.map(\.minY).max())
        XCTAssertEqual(tapRail.slotFrames["s2"]?.minY, tapMaxY, "Tap places Previous nearest thumb at bottom")

        // 3. Button Scrub puts Previous ("s2") in the EXACT same bottom-nearest position.
        let scrubRail = QuickSwitcherRailOverlayController(theme: .appDark)
        scrubRail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        scrubRail.update(projection: proj)
        _ = hostRail(scrubRail)
        scrubRail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        let scrubMaxY = try XCTUnwrap(scrubRail.slotFrames.values.map(\.minY).max())
        XCTAssertEqual(scrubRail.slotFrames["s2"]?.minY, scrubMaxY, "Scrub shares unified bottom-nearest Previous order")
        XCTAssertEqual(tapRail.slotFrames, scrubRail.slotFrames)
    }

    func testFastFlickCommitDuringOpeningSpringConsumesExactlyOnce() throws {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture(count: 4)
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s2"))
        _ = hostRail(rail)

        var selected: [String] = []
        rail.onSelectDestination = { selected.append($0.id) }
        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.reduceMotionOverrideForTesting = false
        // Start with animated=true (240ms spring is in flight!)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: true)
        XCTAssertNil(rail.scrubHighlightedSlotID, "finger still inside anchor button does NOT auto-select Previous")

        let prevRect = try XCTUnwrap(rail.hostSlotFrames["s2"])
        rail.updateScrub(at: CGPoint(x: prevRect.midX, y: prevRect.midY), timestamp: 100.08)
        XCTAssertEqual(rail.scrubHighlightedSlotID, "s2")
        rail.endScrub(at: CGPoint(x: prevRect.midX, y: prevRect.midY), timestamp: 100.12)
        XCTAssertEqual(selected, ["s2"], "fast scrub commit must NOT be blocked by opening spring")
        XCTAssertFalse(rail.isPresented)
    }

    func testVerticalScrubHysteresis10ptAnd40msCooldownEmitExactSelectionTicks() throws {
        let recorder = ShinHapticsRecorder()
        var now: TimeInterval = 200.0
        recorder.clock = { now }
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        rail.clock = { now }
        let (store, tabs) = fixture(count: 4) // s1, s2, s3
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s1"))
        _ = hostRail(rail)

        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        XCTAssertEqual(recorder.events.last?.kind, .impact(.rigid))

        let ordered = rail.hostSlotFrames.sorted { $0.value.minY > $1.value.minY } // bottom to top: 3 cards
        XCTAssertEqual(ordered.count, 3)
        let card0 = ordered[0]
        let card1 = ordered[1]
        let card2 = ordered[2]

        // Enter card 0 at t=200.05 -> tick 1.
        now = 200.05
        rail.updateScrub(at: CGPoint(x: card0.value.midX, y: card0.value.midY), timestamp: now)
        XCTAssertEqual(rail.scrubHighlightedSlotID, card0.key)
        XCTAssertEqual(recorder.selectionCount, 1)

        // Move up to card 1 at t=200.10 (+50ms >= 40ms) -> tick 2.
        now = 200.10
        rail.updateScrub(at: CGPoint(x: card1.value.midX, y: card1.value.midY), timestamp: now)
        XCTAssertEqual(rail.scrubHighlightedSlotID, card1.key)
        XCTAssertEqual(recorder.selectionCount, 2)

        // Oscillate ±4 pt around boundary between card1 and card0 -> hysteresis holds card1, 0 extra ticks!
        let boundaryY = card1.value.maxY + 4
        for offset: CGFloat in [-4, 4, -3, 4, -2, 3] {
            now += 0.05
            rail.updateScrub(at: CGPoint(x: card1.value.midX, y: boundaryY + offset), timestamp: now)
        }
        XCTAssertEqual(rail.scrubHighlightedSlotID, card1.key)
        XCTAssertEqual(recorder.selectionCount, 2)

        // Move to card 2 at +50ms -> tick 3.
        now += 0.050
        rail.updateScrub(at: CGPoint(x: card2.value.midX, y: card2.value.midY), timestamp: now)
        XCTAssertEqual(rail.scrubHighlightedSlotID, card2.key)
        XCTAssertEqual(recorder.selectionCount, 3)

        // Move back to card 1 only 30ms after tick 3 (< 40ms cooldown) -> visual updates, haptic suppressed!
        now += 0.030
        rail.updateScrub(at: CGPoint(x: card1.value.midX, y: card1.value.midY), timestamp: now)
        XCTAssertEqual(rail.scrubHighlightedSlotID, card1.key)
        XCTAssertEqual(recorder.selectionCount, 3, "30ms < 40ms cooldown suppresses selection tick")

        // Move to card 2 at +45ms after tick 3 (>= 40ms cooldown) -> tick 4!
        now += 0.015
        rail.updateScrub(at: CGPoint(x: card2.value.midX, y: card2.value.midY), timestamp: now)
        XCTAssertEqual(rail.scrubHighlightedSlotID, card2.key)
        XCTAssertEqual(recorder.selectionCount, 4)
    }

    func testFocusedCardInnerLiftUnclippedAndShedsUnderPowerAndAccessibility() async throws {
        let power = TestPowerSource()
        let rail = QuickSwitcherRailOverlayController(
            theme: .appDark,
            glassEnvironment: .init(glassAvailable: true, reduceTransparency: false, increaseContrast: false))
        rail.reduceMotionOverrideForTesting = false
        rail.powerStateSource = power
        let (store, tabs) = fixture(count: 4)
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s1"))
        _ = hostRail(rail)

        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        let beforeFrames = rail.slotFrames
        let targetRect = try XCTUnwrap(rail.hostSlotFrames["s1"])
        rail.updateScrub(at: CGPoint(x: targetRect.midX, y: targetRect.midY), timestamp: 100.1)

        XCTAssertEqual(rail.slotFrames, beforeFrames, "card frame & slotFrames stay 100% invariant during focus lift")
        let card = try XCTUnwrap(rail.cardForTesting(slotID: "s1"))
        XCTAssertTrue(CATransform3DIsIdentity(card.layer.transform), "outer hit container stays identity")
        XCTAssertEqual(card.surfaceView.layer.shadowOpacity, 0, "0 added shadows")
        if !UIAccessibility.isReduceTransparencyEnabled {
            XCTAssertFalse(CATransform3DIsIdentity(card.surfaceView.layer.transform), "inner surface lifts in nominal mode")
        }

        // Low Power Mode sheds lift immediately to identity.
        power.set(.init(isLowPowerMode: true))
        await Task.yield()
        XCTAssertTrue(CATransform3DIsIdentity(card.surfaceView.layer.transform))
    }

    func testCancelZoneReturnEmitsSingleSoftImpactAndCommitsZeroSwitches() throws {
        let recorder = ShinHapticsRecorder()
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture(count: 4)
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s1"))
        _ = hostRail(rail)

        var selected: [String] = []
        rail.onSelectDestination = { selected.append($0.id) }
        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        let targetRect = try XCTUnwrap(rail.hostSlotFrames["s1"])
        rail.updateScrub(at: CGPoint(x: targetRect.midX, y: targetRect.midY), timestamp: 100.1)
        XCTAssertEqual(rail.scrubHighlightedSlotID, "s1")

        // Return to cancel zone (point.y >= anchor.minY) twice -> emits .soft(0.40) ONCE.
        rail.updateScrub(at: CGPoint(x: anchor.midX, y: anchor.minY + 10), timestamp: 100.2)
        rail.updateScrub(at: CGPoint(x: anchor.midX, y: anchor.minY + 20), timestamp: 100.3)
        XCTAssertNil(rail.scrubHighlightedSlotID)
        XCTAssertEqual(recorder.impactEvents(style: .soft).count, 1)
        XCTAssertEqual(recorder.impactEvents(style: .soft).first?.intensity ?? 0, 0.40, accuracy: 0.01)

        rail.endScrub(at: CGPoint(x: anchor.midX, y: anchor.minY + 20), timestamp: 100.4)
        XCTAssertTrue(selected.isEmpty)
        XCTAssertTrue(recorder.impactEvents(style: .light).isEmpty)
    }

    func testScrubReleaseCommitsHighlightedSlotWithSingleLightImpact() throws {
        let recorder = ShinHapticsRecorder()
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture(count: 4)
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s1"))
        _ = hostRail(rail)

        var committed: [String] = []
        rail.onSelectScrubDestination = { slot, confirm in
            committed.append(slot.id)
            confirm(true)
        }
        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        let targetRect = try XCTUnwrap(rail.hostSlotFrames["s1"])
        rail.updateScrub(at: CGPoint(x: targetRect.midX, y: targetRect.midY), timestamp: 100.1)
        let selectionsBeforeEnd = recorder.selectionCount
        rail.endScrub(at: CGPoint(x: targetRect.midX, y: targetRect.midY), timestamp: 100.2)

        XCTAssertEqual(committed, ["s1"])
        XCTAssertEqual(recorder.selectionCount, selectionsBeforeEnd, "no duplicate selection haptic on scrub commit")
        XCTAssertEqual(recorder.impactEvents(style: .light).count, 1)
        XCTAssertEqual(recorder.impactEvents(style: .light).first?.intensity ?? 0, 0.85, accuracy: 0.01)
    }

    func testEmptyOneSessionHoldReleasesToInteractiveActionsWithoutScrubbingNew() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture(count: 1)
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: nil))
        var newTapped = 0
        rail.onNewSession = { newTapped += 1 }
        rail.onOpenAllSessions = {}
        _ = hostRail(rail)

        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        // Release over empty card keeps it open for explicit tap, and never fires +New from scrub release.
        let newCenter = rail.newSessionButton.convert(CGPoint(x: rail.newSessionButton.bounds.midX, y: rail.newSessionButton.bounds.midY), to: rail.view)
        rail.updateScrub(at: newCenter, timestamp: 100.1)
        rail.endScrub(at: newCenter, timestamp: 100.2)
        XCTAssertEqual(newTapped, 0, "scrub release never creates a session")
        XCTAssertTrue(rail.isPresented, "empty hold stays open in interactive mode")
    }

    func testRenderAnchoredMorphAndMidScrubMatrix() throws {
        guard let directory = HostRender.outputDirectory else { return }
        let (store, tabs) = fixture(count: 4)
        for (kbName, bottomExcl) in [("kb-down", CGFloat(82)), ("kb-up", CGFloat(394))] {
            for appearance in HostRender.Theme.allCases {
                let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
                for (typeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    for opaque in [false, true] {
                        let rail = QuickSwitcherRailOverlayController(
                            theme: theme,
                            glassEnvironment: .init(glassAvailable: true, reduceTransparency: opaque, increaseContrast: false))
                        rail.reduceMotionOverrideForTesting = false
                        rail.configuration = .init(topExclusion: 59, bottomExclusion: bottomExcl)
                        rail.onOpenAllSessions = {}
                        rail.onNewSession = {}
                        var latch = SessionWorkingSetLatch()
                        rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s2"))
                        let root = hostRail(rail, size: CGSize(width: 393, height: 852), theme: appearance, category: category)
                        let anchor = CGRect(x: 257, y: 852 - bottomExcl, width: 44, height: 48)
                        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
                        if let prev = rail.hostSlotFrames["s2"] {
                            rail.updateScrub(at: CGPoint(x: prev.midX, y: prev.midY), timestamp: 100.1)
                        }
                        let png = try HostRender.png(of: root, size: CGSize(width: 393, height: 852), theme: appearance, contentSizeCategory: category)
                        XCTAssertGreaterThan(png.count, 5000)
                        try HostRender.write(png, name: "pr2-scrub-\(kbName)-\(appearance.rawValue)-\(typeName)-\(opaque ? "opaque" : "glass")", to: directory)
                    }
                }
            }
        }
        // RTL anchored rail render.
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            let rail = QuickSwitcherRailOverlayController(
                theme: theme,
                glassEnvironment: .init(glassAvailable: true, reduceTransparency: true, increaseContrast: false))
            rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
            rail.onOpenAllSessions = {}
            rail.onNewSession = {}
            var latch = SessionWorkingSetLatch()
            rail.update(projection: makeProjection(tabs, store: store, latch: &latch, current: "s0", previous: "s2"))
            let root = hostRail(rail, size: CGSize(width: 393, height: 852), theme: appearance, rtl: true)
            let anchor = CGRect(x: 92, y: 770, width: 44, height: 48)
            rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
            if let prev = rail.hostSlotFrames["s2"] {
                rail.updateScrub(at: CGPoint(x: prev.midX, y: prev.midY), timestamp: 100.1)
            }
            let png = try HostRender.png(of: root, size: CGSize(width: 393, height: 852), theme: appearance)
            try HostRender.write(png, name: "pr2-scrub-rtl-\(appearance.rawValue)", to: directory)
        }
    }
}
#endif
