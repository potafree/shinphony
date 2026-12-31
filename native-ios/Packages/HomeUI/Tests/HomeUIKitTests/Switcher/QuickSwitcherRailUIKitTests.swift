#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import ShinKit
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class QuickSwitcherRailUIKitTests: XCTestCase {

    func testRailNameFirstRenders() throws {
        guard let output = HostRender.outputDirectory else { return }
        let store = HerdrTreeStore()
        let tabs = [
            OpenSession(id: "a", serverID: "s", title: "Codex — Project",
                        target: .init(manager: .hc, name: "t1", agent: "Codex", hcCoreId: "core", hcCreatedMs: 1, hcName: "Project"),
                        status: .connected, hasCustomTitle: false),
            OpenSession(id: "b", serverID: "s", title: "Codex — Project · t2",
                        target: .init(manager: .hc, name: "t2", agent: "Codex", hcCoreId: "core", hcCreatedMs: 2, hcName: "Project"),
                        status: .connected, hasCustomTitle: false),
            OpenSession(id: "c", serverID: "s", title: "Pi — 研发", target: .init(manager: .hc, name: "t3", agent: "pi"),
                        status: .connected, hasCustomTitle: true),
            OpenSession(id: "d", serverID: "s", title: "peer/t4",
                        target: .init(manager: .hc, name: "peer/t4", agent: "agy"), status: .connected, hasCustomTitle: false)
        ]
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                let root = UIViewController()
                root.view.backgroundColor = theme.terminal.background.uiColor
                let rail = QuickSwitcherRailOverlayController(theme: theme, glassEnvironment:
                    .init(glassAvailable: true, reduceTransparency: true, increaseContrast: false))
                var latch = SessionWorkingSetLatch()
                rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
                rail.attach(to: root, host: root.view)
                rail.reveal(animated: false)
                let data = try HostRender.png(of: root, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                try HostRender.write(data, name: "pr2-rail-\(appearance.rawValue)-\(type)", to: output)
            }
        }
    }



    func testPrimaryAndCollisionMetadataStayReadableAndSpokenOnce() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, base) = fixture()
        var tabs = Array(base.prefix(2))
        tabs[0].title = "Project"
        tabs[1].title = "Project"
        var latch = SessionWorkingSetLatch()
        let projected = projection(tabs, store: store, latch: &latch, current: "a")
        XCTAssertEqual(projected.current?.title, "Project")
        XCTAssertEqual(projected.switchableSlots.first?.title, "Project")
        XCTAssertNotEqual(projected.current?.displayMetadata, projected.switchableSlots.first?.displayMetadata)
        rail.update(projection: projected)
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        XCTAssertTrue(rail.isPresented)
    }


    private func fixture() -> (HerdrTreeStore, [OpenSession]) {
        let store = HerdrTreeStore()
        let parent = RemoteSessionTarget(manager: .hc, name: "t1")
        let leaf = RemoteSessionTarget(manager: .hc, name: "t2", hcParent: "t1")
        let otherLeaf = RemoteSessionTarget(manager: .hc, name: "t3", hcParent: "t1")
        store.record(rows: HcProvider.parseListJSON(#"{"terminals":[{"address":"t1"},{"address":"t2","parent":"t1"},{"address":"t3","parent":"t1","status":"blocked"}]}"#),
                     for: parent, serverID: "s", source: .discoveryRead, startedEpoch: store.beginEpoch())
        return (store, [
            .init(id: "a", serverID: "s", title: "Coordinator", target: parent, status: .connected),
            .init(id: "b", serverID: "s", title: "Build logs"),
            .init(id: "c", serverID: "s", title: "Deploy", status: .connecting),
            .init(id: "leaf", serverID: "s", title: "Review helper", target: leaf, status: .connected),
            .init(id: "leaf2", serverID: "s", title: "Approval helper", target: otherLeaf, status: .connected)
        ])
    }

    private func projection(_ tabs: [OpenSession], store: HerdrTreeStore, latch: inout SessionWorkingSetLatch,
                            current: String, previous: String? = nil, urgent: Set<String> = []) -> QuickSwitcherRailProjection {
        .build(openSessions: tabs, currentID: current, previousID: previous, treeStore: store,
               latch: &latch, needsYouIDs: urgent)
    }

    func testRevealAndCancelInvokeZeroCapturesOrFocus() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        var activations = 0
        var covers: [Bool] = []
        rail.onSelectSession = { _ in activations += 1 }
        rail.onOverlayCoverChange = { covers.append($0) }
        rail.reveal(animated: false)
        rail.cancel(animated: false)
        XCTAssertEqual(activations, 0)
        XCTAssertEqual(covers, [true, false])
    }

    func testDuoLaptopDisablesRailForLowerSheet() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.configuration = .init(isDuoLaptop: true)
        rail.reveal(animated: false)
        XCTAssertFalse(rail.isPresented)
        XCTAssertFalse(rail.canReveal)
    }

    func testFrozenFramesAcrossFocusAttentionAndRemoval() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        let before = rail.slotFrames
        XCTAssertEqual(before.count, 2)
        XCTAssertNil(before["a"], "Current has its own pinned card")
        for previous in ["b", "c", "b"] {
            rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a", previous: previous, urgent: ["leaf"]))
            rail.view.setNeedsLayout()
            rail.view.layoutIfNeeded()
            XCTAssertEqual(rail.slotFrames, before)
        }
        rail.update(projection: projection(tabs.filter { $0.id != "b" }, store: store, latch: &latch, current: "a"))
        rail.view.setNeedsLayout()
        rail.view.layoutIfNeeded()
        XCTAssertEqual(rail.slotFrames["c"], before["c"])
        XCTAssertNil(rail.slotFrames["b"])
        XCTAssertNil(rail.slotFrames["a"])

    }

    func testViewingLeafPreservesStableCoordinatorSlots() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        let before = rail.slotFrames
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "leaf"))
        rail.view.setNeedsLayout()
        rail.view.layoutIfNeeded()
        XCTAssertFalse(rail.isPresented)
        XCTAssertEqual(rail.slotFrames, before)
        XCTAssertNil(rail.slotFrames["leaf"])
    }

    func testRailRenderMatrix() throws {
        guard let directory = HostRender.outputDirectory else { return }
        let (store, tabs) = fixture()
        for (name, size, pad, landscape) in [
            ("iphone-p", CGSize(width: 393, height: 852), false, false),
            ("iphone-l", CGSize(width: 852, height: 393), false, true),
            ("ipad", CGSize(width: 1024, height: 1366), true, false),
            ("duo-folded", CGSize(width: 393, height: 678), false, false),
            ("keyboard", CGSize(width: 393, height: 852), false, false),
            ("rtl-side-rail", CGSize(width: 453, height: 852), false, false),
            ("all-offline", CGSize(width: 393, height: 852), false, false),
            ("reduce-motion", CGSize(width: 393, height: 852), false, false)
        ] {
            for appearance in HostRender.Theme.allCases {
                for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                    for opaque in [false, true] {
                        let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
                        let root = UIViewController()
                        root.view.backgroundColor = theme.terminal.background.uiColor
                        let rail = QuickSwitcherRailOverlayController(theme: theme, glassEnvironment:
                            .init(glassAvailable: true, reduceTransparency: opaque, increaseContrast: false))
                        rail.configuration = .init(topExclusion: 54, bottomExclusion: name == "keyboard" ? 442 : 48,
                                                   trailingSafeInset: name == "rtl-side-rail" ? 60 : (landscape ? 59 : 0), isPad: pad, isLandscape: landscape)
                        if name == "rtl-side-rail" { root.view.semanticContentAttribute = .forceRightToLeft }
                        if name == "reduce-motion" { rail.reduceMotionOverrideForTesting = true }
                        var displayTabs = tabs
                        if name == "all-offline" {
                            for index in displayTabs.indices { displayTabs[index].status = .disconnected }
                        }
                        var latch = SessionWorkingSetLatch()
                        let screenshot = UIGraphicsImageRenderer(size: CGSize(width: 160, height: 100)).image { context in
                            theme.terminal.background.uiColor.setFill()
                            context.fill(CGRect(x: 0, y: 0, width: 160, height: 100))
                            ("$ build\nAll tests passed." as NSString).draw(at: CGPoint(x: 8, y: 8), withAttributes: [
                                .font: UIFont.monospacedSystemFont(ofSize: 12, weight: .regular),
                                .foregroundColor: theme.terminal.foreground.uiColor
                            ])
                        }
                        let now = Date(timeIntervalSince1970: 1_700_000_000)
                        rail.update(projection: projection(displayTabs, store: store, latch: &latch,
                                                           current: landscape && !category.isAccessibilityCategory ? "b" : "leaf",
                                                           previous: "a", urgent: ["leaf", "leaf2"]),
                                    previews: ["a": .init(image: screenshot, capturedAt: now.addingTimeInterval(-120), isOffline: name == "all-offline")],
                                    now: now)
                        rail.onOpenAllSessions = {}
                        rail.onNewSession = {}
                        rail.attach(to: root, host: root.view)
                        rail.reveal(animated: false)
                        let image = try HostRender.png(of: root, size: size, theme: appearance, contentSizeCategory: category)
                        try HostRender.write(image, name: "pr1-rail-\(name)-\(appearance.rawValue)-\(type)-\(opaque ? "opaque" : "glass")", to: directory)
                        if category.isAccessibilityCategory && (name == "keyboard" || landscape) {
                            rail.scrollView.contentOffset.y = max(0, min(rail.scrollView.contentSize.height - rail.scrollView.bounds.height,
                                                                       rail.slotFrames["a"]?.minY ?? 0))
                            let scrolled = try HostRender.png(of: root, size: size, theme: appearance, contentSizeCategory: category)
                            try HostRender.write(scrolled, name: "pr1-rail-\(name)-\(appearance.rawValue)-\(type)-\(opaque ? "opaque" : "glass")-scrolled", to: directory)
                        }
                    }
                }
            }
        }
    }

    func testEmptyOtherRenderMatrix() throws {
        guard let directory = HostRender.outputDirectory else { return }
        let (store, tabs) = fixture()
        for appearance in HostRender.Theme.allCases {
            for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                for opaque in [false, true] {
                    for keyboard in [false, true] {
                        let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
                        let root = UIViewController()
                        root.view.backgroundColor = theme.terminal.background.uiColor
                        let rail = QuickSwitcherRailOverlayController(theme: theme, glassEnvironment:
                            .init(glassAvailable: true, reduceTransparency: opaque, increaseContrast: false))
                        rail.configuration = .init(topExclusion: 54, bottomExclusion: keyboard ? 442 : 48)
                        rail.onOpenAllSessions = {}
                        rail.onNewSession = {}
                        var latch = SessionWorkingSetLatch()
                        rail.update(projection: projection(Array(tabs.prefix(1)), store: store, latch: &latch, current: "a"))
                        rail.attach(to: root, host: root.view)
                        rail.reveal(animated: false)
                        let image = try HostRender.png(of: root, size: HostRender.Device.iPhone.size,
                                                       theme: appearance, contentSizeCategory: category)
                        XCTAssertTrue(rail.isPresented)
                        XCTAssertGreaterThanOrEqual(rail.allSessionsButton.bounds.height, 44)
                        XCTAssertGreaterThanOrEqual(rail.newSessionButton.bounds.height, 44)
                        try HostRender.write(image, name: "pr1-empty-\(keyboard ? "keyboard-up" : "keyboard-down")-\(appearance.rawValue)-\(type)-\(opaque ? "opaque" : "glass")", to: directory)
                    }
                }
            }
        }
    }

    func testGlassViewUsesFrameLayoutAndAttachExpandsFromZeroBounds() {
        let host = UIViewController()
        host.view.frame = .zero
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        var latch = SessionWorkingSetLatch()
        let tabs = [
            OpenSession(id: "a", serverID: "s1", title: "Coordinator", status: .connected),
            OpenSession(id: "b", serverID: "s1", title: "Build logs", status: .connected)
        ]
        rail.update(projection: projection(tabs, store: HerdrTreeStore(), latch: &latch, current: "a", previous: "b"))
        rail.attach(to: host, host: host.view)
        rail.configuration = .init(topExclusion: 54, bottomExclusion: 48)
        host.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        rail.reveal(animated: false)
        rail.view.layoutIfNeeded()
        XCTAssertTrue(rail.glassView.translatesAutoresizingMaskIntoConstraints)
        XCTAssertEqual(rail.view.bounds.size, CGSize(width: 393, height: 852))
        XCTAssertGreaterThan(rail.glassView.frame.width, 200)
        XCTAssertGreaterThan(rail.glassView.frame.height, 400)
    }
    func testCurrentOnceAndViewportAnchorsSurviveLiveUpdates() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        XCTAssertNil(rail.slotFrames["a"])
        let anchor = rail.scrollView.frame
        let before = rail.slotFrames["b"].map { rail.scrollView.convert($0, to: rail.view) }
        let offset = rail.scrollView.contentOffset
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a", urgent: ["leaf"]))
        rail.view.layoutIfNeeded()
        XCTAssertEqual(rail.scrollView.frame, anchor)
        XCTAssertEqual(rail.slotFrames["b"].map { rail.scrollView.convert($0, to: rail.view) }, before)
        XCTAssertEqual(rail.scrollView.contentOffset, offset)
    }

    func testKeyboardLandscapeFoldAndAXDoNotClip() {
        XCTAssertEqual(QuickSwitcherRailLayout.rowHeight(height: 700, accessible: false, landscape: false), 68)
        XCTAssertEqual(QuickSwitcherRailLayout.rowHeight(height: 340, accessible: false, landscape: false), 60)
        XCTAssertEqual(QuickSwitcherRailLayout.rowHeight(height: 275, accessible: false, landscape: true), 48)
    }

    func testBottomLeftMarkersSurviveLayoutAndReuse() throws {
        XCTAssertEqual(QuickSwitcherRailLayout.crop(image: CGSize(width: 450, height: 720),
                                                   viewport: CGSize(width: 80, height: 50)),
                       CGRect(x: 0, y: 0.609375, width: 1, height: 0.390625))
        XCTAssertEqual(QuickSwitcherRailLayout.crop(image: CGSize(width: 960, height: 450),
                                                   viewport: CGSize(width: 80, height: 50)),
                       CGRect(x: 0, y: 0, width: 0.75, height: 1))
        let rail = QuickSwitcherRailOverlayController(theme: .appLight,
            glassEnvironment: .init(glassAvailable: false, reduceTransparency: true, increaseContrast: false))
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        let projection = projection(tabs, store: store, latch: &latch, current: "leaf")
        let size = CGSize(width: 393, height: 852)
        func marker(_ size: CGSize, blueRect: CGRect) -> UIImage {
            UIGraphicsImageRenderer(size: size).image { context in
                UIColor.red.setFill()
                context.fill(CGRect(origin: .zero, size: size))
                UIColor.blue.setFill()
                context.fill(blueRect)
            }
        }
        let tall = marker(CGSize(width: 450, height: 720), blueRect: CGRect(x: 0, y: 430, width: 450, height: 290))
        rail.update(projection: projection, previews: ["a": .init(image: tall, capturedAt: Date(), isOffline: false)])
        rail.reveal(animated: false)
        let firstImage = try HostRender.png(of: rail, size: size, theme: .light)
        func visiblePreview(in view: UIView) -> UIView? {
            if view.accessibilityIdentifier == "quick-switch.preview", !view.isHidden { return view }
            return view.subviews.lazy.compactMap(visiblePreview).first
        }
        let preview = try XCTUnwrap(visiblePreview(in: rail.view))
        let frame = preview.convert(preview.bounds, to: rail.view)
        func assertBlue(_ data: Data) throws {
            let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
            let pixel = try XCTUnwrap(image.cropping(to: CGRect(x: frame.midX * 2, y: frame.midY * 2, width: 1, height: 1)))
            var bytes = [UInt8](repeating: 0, count: 4)
            bytes.withUnsafeMutableBytes { buffer in
                let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8,
                    bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                context?.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
            XCTAssertGreaterThan(bytes[2], 200)
            XCTAssertLessThan(bytes[0], 30)
        }
        try assertBlue(firstImage)
        let wide = marker(CGSize(width: 960, height: 450), blueRect: CGRect(x: 0, y: 0, width: 720, height: 450))
        rail.update(projection: projection, previews: ["a": .init(image: wide, capturedAt: Date(), isOffline: false)])
        try assertBlue(HostRender.png(of: rail, size: size, theme: .light))
        XCTAssertTrue(preview === visiblePreview(in: rail.view))
        rail.update(projection: projection, previews: [:])
        _ = try HostRender.png(of: rail, size: size, theme: .light)
        XCTAssertNil(visiblePreview(in: rail.view))

    }

    func testInterruptedDismissCannotUncoverNewOwner() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        var old: [Bool] = []
        var replacement: [Bool] = []
        rail.onOverlayCoverChange = { old.append($0) }
        rail.reveal(animated: false)
        rail.cancel(animated: true)
        rail.detach()
        rail.onOverlayCoverChange = { replacement.append($0) }
        rail.reveal(animated: false)
        rail.cancel(animated: false)
        XCTAssertEqual(old, [true, false])
        XCTAssertEqual(replacement, [true, false])
    }

    func testEffectAncestorsOpaqueAndEveryTransformResets() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        rail.reduceMotionOverrideForTesting = false
        rail.applyProgress(0.5)
        XCTAssertEqual(rail.view.alpha, 1)
        XCTAssertEqual(rail.glassView.alpha, 1)
        rail.cancel(animated: false)
        XCTAssertEqual(rail.view.alpha, 1)
        XCTAssertEqual(rail.glassView.alpha, 1)
        XCTAssertTrue(CATransform3DIsIdentity(rail.foregroundStage.layer.transform))
    }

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
            let callback = lock.withLock { self.value = value; return handler }
            callback?(value)
        }
    }

    func testLivePowerAndAccessibilityChangesShedMotion() async throws {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark,
            glassEnvironment: .init(glassAvailable: true, reduceTransparency: false, increaseContrast: false))
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        let power = TestPowerSource()
        rail.reduceMotionOverrideForTesting = false
        rail.powerStateSource = power
        rail.configuration = .init(topExclusion: 59, bottomExclusion: 82)
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        let root = UIViewController()
        rail.attach(to: root, host: root.view)
        HostRender.host(root, size: CGSize(width: 393, height: 852))
        root.view.layoutIfNeeded()
        let anchor = CGRect(x: 260, y: 770, width: 44, height: 48)
        rail.beginScrub(from: anchor, at: CGPoint(x: anchor.midX, y: anchor.midY), animated: false)
        let targetRect = try XCTUnwrap(rail.hostSlotFrames["b"])
        rail.updateScrub(at: CGPoint(x: targetRect.midX, y: targetRect.midY), timestamp: 100.1)
        XCTAssertEqual(rail.scrubHighlightedSlotID, "b")
        let card = try XCTUnwrap(rail.cardForTesting(slotID: "b"))
        if !UIAccessibility.isReduceTransparencyEnabled {
            XCTAssertFalse(CATransform3DIsIdentity(card.surfaceView.layer.transform))
        }
        power.set(.init(isLowPowerMode: true))
        // The production observer relays power events to the main actor.
        await Task.yield()
        XCTAssertTrue(CATransform3DIsIdentity(card.surfaceView.layer.transform))
        rail.cancel(animated: false)
        XCTAssertFalse(QuickSwitcherRailMotion.allowsPerspective(reduceMotion: true, reduceTransparency: false,
                                                                accessible: false, constrained: false))
        XCTAssertFalse(QuickSwitcherRailMotion.allowsPerspective(reduceMotion: false, reduceTransparency: true,
                                                                accessible: false, constrained: false))
        XCTAssertFalse(QuickSwitcherRailMotion.allowsPerspective(reduceMotion: false, reduceTransparency: false,
                                                                accessible: false, constrained: true))
        XCTAssertFalse(QuickSwitcherRailMotion.allowsPerspective(reduceMotion: false, reduceTransparency: false,
                                                                accessible: true, constrained: false))
    }


    func testOneSessionRevealPresentsCompactCardAndSurvivesLiveUpdate() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        let projected = projection(Array(tabs.prefix(1)), store: store, latch: &latch, current: "a")
        rail.update(projection: projected)
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        XCTAssertTrue(rail.isPresented)
        XCTAssertLessThan(rail.glassView.frame.height, 400)
        rail.update(projection: projected)
        XCTAssertTrue(rail.isPresented)
    }

    func testLastDestinationRemovalKeepsCurrentAndUtilitiesVisible() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        rail.update(projection: projection(Array(tabs.prefix(1)), store: store, latch: &latch, current: "a"))
        HostRender.host(rail, size: CGSize(width: 393, height: 852))
        XCTAssertTrue(rail.isPresented)
        XCTAssertTrue(rail.slotFrames.isEmpty)
    }

    func testLandscapeTrailingSafeInsetKeepsGlassViewClearOfDynamicIsland() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.configuration = .init(trailingSafeInset: 59, isLandscape: true)
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        HostRender.host(rail, size: CGSize(width: 852, height: 393))
        XCTAssertLessThanOrEqual(rail.glassView.frame.maxX, 785)
    }

    func testAnchoredCardPermittedWhenSidebarVisible() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        let root = UIViewController()
        rail.configuration = .init(sidebarVisible: true, isPad: true)
        rail.attach(to: root, host: root.view)
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        rail.reveal(animated: false)
        XCTAssertTrue(rail.isPresented)
    }

    func testUtilityCallbacksReleaseCoverAndConsumeOnce() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        var covers: [Bool] = []
        var all = 0
        var new = 0
        rail.onOverlayCoverChange = { covers.append($0) }
        rail.onOpenAllSessions = { XCTAssertEqual(covers, [true, false]); all += 1 }
        rail.onNewSession = { XCTAssertEqual(covers, [true, false, true, false]); new += 1 }
        rail.reveal(animated: false)
        rail.allSessionsButton.sendActions(for: .touchUpInside)
        rail.allSessionsButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(all, 1)
        rail.reveal(animated: false)
        rail.newSessionButton.sendActions(for: .touchUpInside)
        rail.newSessionButton.sendActions(for: .touchUpInside)
        XCTAssertEqual(new, 1)
    }

    func testRejectedRevealRollsBackExistingCover() {
        let rail = QuickSwitcherRailOverlayController(theme: .appDark)
        let (store, tabs) = fixture()
        var latch = SessionWorkingSetLatch()
        rail.update(projection: projection(tabs, store: store, latch: &latch, current: "a"))
        var covers: [Bool] = []
        rail.onOverlayCoverChange = { covers.append($0) }
        rail.reveal(animated: false)
        rail.permitsPresentation = { false }
        rail.reveal(animated: false)
        XCTAssertFalse(rail.isPresented)
        XCTAssertEqual(covers, [true, false])
    }

}
#endif
