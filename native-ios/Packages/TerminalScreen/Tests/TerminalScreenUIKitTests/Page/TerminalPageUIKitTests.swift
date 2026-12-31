#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinDesign
import ShinModels
import Sessions
import TerminalCore
import TerminalUI
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class TerminalPageUIKitTests: XCTestCase {
    private func assertKeyBarDocksAboveTheBottomSafeArea(device: HostRender.Device, file: StaticString = #filePath,
                                                         line: UInt = #line) throws {
        let system = try PageFixtures.page(device: device, edges: .system)
        system.loadViewIfNeeded()
        let guide = system.view.keyboardLayoutGuide
        XCTAssertTrue(system.view.constraints.contains { constraint in
            let pair = [(constraint.firstItem, constraint.firstAttribute), (constraint.secondItem, constraint.secondAttribute)]
            return pair.contains { $0.0 === system.column && $0.1 == .bottom } && pair.contains { $0.0 === guide && $0.1 == .top }
                && constraint.constant == 0 && constraint.relation == .equal && constraint.isActive
        }, file: file, line: line)
        XCTAssertEqual(system.column.arrangedSubviews.last, system.composerView, file: file, line: line)
        XCTAssertTrue(system.composerView.isHidden, file: file, line: line)

        let page = PageFixtures.host(try PageFixtures.page(device: device), device: device)
        let keyBar = PageFixtures.frame(of: page.keyBar, in: page)
        let canvas = PageFixtures.frame(of: page.canvas, in: page)
        let safeBottom = device.size.height - PageFixtures.safeArea(device).bottom
        XCTAssertEqual(keyBar.maxY, safeBottom, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(keyBar.minX, 0, file: file, line: line)
        XCTAssertEqual(keyBar.width, device.size.width, file: file, line: line)
        XCTAssertGreaterThanOrEqual(keyBar.height, TerminalKeyBarView.minimumHeight, file: file, line: line)
        XCTAssertEqual(canvas.maxY, keyBar.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(page.view.backgroundColor, page.theme.frame.uiColor, file: file, line: line)
        XCTAssertEqual(page.keyBar.backgroundColor, page.theme.frame.uiColor, file: file, line: line)
    }

    func testWithTheKeyboardDownTheKeyBarDocksAboveTheBottomSafeAreaOnIPhone() throws {
        try assertKeyBarDocksAboveTheBottomSafeArea(device: .iPhone)
    }

    func testWithTheKeyboardDownTheKeyBarDocksAboveTheBottomSafeAreaOnIPad() throws {
        try assertKeyBarDocksAboveTheBottomSafeArea(device: .iPad)
    }

    // MARK: - Keyboard key (#740)

    /// The host window cannot hold a first responder (as in the HomeUI and OnboardingUI tests), so the terminal's
    /// focus is stood in for: the page's calls are counted and the terminal's focus callback is fired as UIKit would.
    /// That the keyboard really leaves and returns is tier B.
    @MainActor
    private final class FocusStandIn {
        var focused = false
        var focusCalls = 0
        var resignCalls = 0

        func install(on page: TerminalPageViewController) {
            page.setInputFocusForTesting(TerminalPageViewController.InputFocus(
                isFocused: { [unowned self] in focused },
                focus: { [unowned self, unowned page] in
                    focusCalls += 1
                    focused = true
                    page.terminalView.onInputFocusChange?(true)
                },
                resign: { [unowned self, unowned page] in
                    resignCalls += 1
                    focused = false
                    page.terminalView.onInputFocusChange?(false)
                }))
        }
    }

    func testKeyboardKeyResignsTheTerminalAndKeyBarStays() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let focus = FocusStandIn()
        focus.install(on: page)
        focus.focused = true
        page.terminalView.onInputFocusChange?(true)
        XCTAssertTrue(page.keyBar.isKeyboardVisible)
        let before = PageFixtures.frame(of: page.keyBar, in: page)

        try XCTUnwrap(page.keyBar.keyboardButton).sendActions(for: .touchUpInside)
        PageFixtures.settle(page.view)
        XCTAssertEqual(focus.resignCalls, 1, "Hide keyboard resigns the terminal")
        XCTAssertEqual(focus.focusCalls, 0)
        XCTAssertFalse(page.keyBar.isKeyboardVisible)
        XCTAssertFalse(page.keyBar.isHidden, "the key bar stays with the keyboard down")
        XCTAssertEqual(PageFixtures.frame(of: page.keyBar, in: page), before)
        XCTAssertTrue(page.composerView.isHidden)
    }

    func testKeyboardKeyFocusesTheTerminalWhenKeyboardIsDown() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let focus = FocusStandIn()
        focus.install(on: page)
        XCTAssertFalse(page.keyBar.isKeyboardVisible)
        try XCTUnwrap(page.keyBar.keyboardButton).sendActions(for: .touchUpInside)
        XCTAssertEqual(focus.focusCalls, 1, "Show keyboard focuses the terminal")
        XCTAssertEqual(focus.resignCalls, 0)
        XCTAssertTrue(page.keyBar.isKeyboardVisible)
    }

    /// Without the stand-in the page talks to the real view: on the host nothing can take focus, so a press asks the
    /// terminal to focus and the key keeps saying "Show keyboard".
    func testKeyboardKeyUsesTheTerminalViewByDefault() throws {
        let page = PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        try XCTUnwrap(page.keyBar.keyboardButton).sendActions(for: .touchUpInside)
        XCTAssertEqual(page.keyBar.isKeyboardVisible, page.terminalView.isFirstResponder)
    }

    func testStatusLineTakesOnlyItsOwnHeightAndTopBarIconsSitCentred() throws {
        for device in [HostRender.Device.iPhone, .iPad] {
            let page = PageFixtures.host(
                try PageFixtures.page(session: PageFixtures.session(.failed, failure: nil), device: device), device: device)
            let status = PageFixtures.frame(of: page.statusBar, in: page)
            let canvas = PageFixtures.frame(of: page.canvas, in: page)
            XCTAssertLessThanOrEqual(status.height, 64, device.name)
            XCTAssertEqual(canvas.minY, status.maxY, accuracy: 0.5, device.name)
            XCTAssertGreaterThan(canvas.height, device.size.height / 2, device.name)
            for button in [page.topBar.backButton, page.topBar.moreButton] {
                let image = try XCTUnwrap(button.imageView)
                let center = image.convert(CGPoint(x: image.bounds.midX, y: image.bounds.midY), to: button)
                XCTAssertEqual(center.x, button.bounds.midX, accuracy: 1, "\(device.name) \(button.accessibilityLabel ?? "")")
                XCTAssertEqual(center.y, button.bounds.midY, accuracy: 1, "\(device.name) \(button.accessibilityLabel ?? "")")
            }
        }
    }

    func testBarsKeepTheirControlsInsideEachHorizontalSafeAreaEdge() throws {
        for (left, right) in [(CGFloat(47), CGFloat(0)), (0, 47), (47, 21)] {
            let safe = PageFixtures.safeArea(.iPhone)
            let page = PageFixtures.host(try PageFixtures.page(
                session: PageFixtures.session(.failed, failure: nil),
                edges: .fixed(top: Double(safe.top), bottom: Double(safe.bottom), left: Double(left), right: Double(right))),
                device: .iPhone)
            let width = HostRender.Device.iPhone.size.width
            let label = "left \(left) right \(right)"
            for view in [page.topBar.backButton, page.statusBar.dot, page.keyBar.scrollView] as [UIView] {
                XCTAssertGreaterThanOrEqual(PageFixtures.frame(of: view, in: page).minX, left, label)
            }
            for view in [page.topBar.moreButton, page.statusBar.retryButton, page.keyBar.scrollView] as [UIView] {
                XCTAssertLessThanOrEqual(PageFixtures.frame(of: view, in: page).maxX, width - right, label)
            }
            XCTAssertEqual(PageFixtures.frame(of: page.keyBar, in: page).width, width, label)
        }
    }

    func testOpeningASessionTheUserDisconnectedOffersReconnectWithoutAsking() async throws {
        var session = PageFixtures.session(.disconnected)
        session.userDisconnected = true
        let page = PageFixtures.host(try PageFixtures.page(session: session), device: .iPhone)
        let registry = ScriptedSessionRegistry(snapshot: RegistrySnapshot(sessions: [session], activeID: session.id))
        let link = TerminalPageLink(registry: registry, sessionID: session.id, page: page)
        await link.start()
        await link.lastCall?.value
        let calls = await registry.calls
        XCTAssertFalse(calls.contains(.retry(session.id)))
        XCTAssertEqual(page.statusBar.banner?.message, "Disconnected")
        XCTAssertEqual(page.statusBar.banner?.retryTitle, "Reconnect")
        XCTAssertTrue(page.bridge.isReadOnly)
        link.stop()
    }

    func testTheTerminalIsReadOnlyUntilTheSessionIsConnected() throws {
        let page = PageFixtures.host(try PageFixtures.page(session: PageFixtures.session(.disconnected)), device: .iPhone)
        XCTAssertTrue(page.bridge.isReadOnly)
        for status in [SessionStatus.connecting, .reconnecting, .failed, .needsUser(.target)] {
            page.apply(session: PageFixtures.session(status))
            XCTAssertTrue(page.bridge.isReadOnly, "\(status)")
        }
        page.apply(session: PageFixtures.session(.connected))
        XCTAssertFalse(page.bridge.isReadOnly)
    }

    func testTheKeyboardFollowsTheThemeBrightness() throws {
        for (name, theme, terminalTheme, host) in PageFixtures.themes {
            let page = PageFixtures.host(try PageFixtures.page(theme: theme, terminalTheme: terminalTheme),
                                         device: .iPhone, theme: host)
            XCTAssertEqual(page.keyboardAppearance, theme.isDark ? .dark : .light, name)
            XCTAssertEqual(page.terminalView.keyboardAppearance, page.keyboardAppearance, name)
        }
    }

    func testEveryKeyLabelIsFullyShownAtAX3() throws {
        let page = try PageFixtures.page()
        page.keyBar.setItems(KeyBarItem.fullSet)
        PageFixtures.host(page, device: .iPhone, category: .accessibilityExtraExtraExtraLarge)
        // R3a: Return sits in the fixed trailing slot, not in the scrolling row.
        XCTAssertEqual(page.keyBar.keys.count, KeyBarItem.fullSet.count - 1)
        let content = page.keyBar.scrollView.contentSize
        for key in page.keyBar.keys {
            let label = key.titleLabel
            let natural = label.intrinsicContentSize
            XCTAssertGreaterThanOrEqual(label.bounds.width + 0.5, natural.width, key.item.identifier)
            XCTAssertGreaterThanOrEqual(label.bounds.height + 0.5, natural.height, key.item.identifier)
            let inKey = label.convert(label.bounds, to: key)
            XCTAssertTrue(key.bounds.insetBy(dx: -0.5, dy: -0.5).contains(inKey), key.item.identifier)
            let inContent = key.convert(key.bounds, to: page.keyBar.scrollView)
            XCTAssertGreaterThanOrEqual(inContent.minX, 0, key.item.identifier)
            XCTAssertLessThanOrEqual(inContent.maxX, content.width + 0.5, key.item.identifier)
            XCTAssertGreaterThanOrEqual(inContent.minY, 0, key.item.identifier)
            XCTAssertLessThanOrEqual(inContent.maxY, page.keyBar.scrollView.bounds.height + 0.5, key.item.identifier)
            XCTAssertGreaterThanOrEqual(key.bounds.width, 44, key.item.identifier)
            XCTAssertGreaterThanOrEqual(key.bounds.height, 44, key.item.identifier)
        }
        let large = ShinTypography.font(for: .body, category: .large).pointSize
        XCTAssertGreaterThan(page.keyBar.keys[0].titleLabel.font.pointSize, large)
        let firstVisible = page.keyBar.keys.prefix { key in
            key.convert(key.bounds, to: page.keyBar.scrollView).maxX <= page.keyBar.scrollView.bounds.width
        }
        XCTAssertFalse(firstVisible.isEmpty)
    }

    func testTheStatusLineTakesItsOwnPlaceAboveTheCanvasAndRetryAsksTheRegistry() async throws {
        let page = PageFixtures.host(try PageFixtures.page(session: PageFixtures.session(.failed, failure: nil)),
                                     device: .iPhone)
        let top = PageFixtures.frame(of: page.topBar, in: page)
        let status = PageFixtures.frame(of: page.statusBar, in: page)
        let canvas = PageFixtures.frame(of: page.canvas, in: page)
        XCTAssertFalse(page.statusBar.isHidden)
        XCTAssertEqual(status.minY, top.maxY, accuracy: 0.5)
        XCTAssertEqual(canvas.minY, status.maxY, accuracy: 0.5)
        XCTAssertFalse(status.intersects(PageFixtures.frame(of: page.terminalView, in: page)))
        XCTAssertFalse(page.statusBar.retryButton.isHidden)
        XCTAssertEqual(page.statusBar.backgroundColor, page.theme.frame.uiColor)
        XCTAssertEqual(page.statusBar.retryButton.configuration?.background.backgroundColor, .clear)

        let registry = ScriptedSessionRegistry(snapshot: RegistrySnapshot(sessions: [page.session], activeID: page.session.id))
        let link = TerminalPageLink(registry: registry, sessionID: page.session.id, page: page)
        await link.start()
        page.statusBar.retryButton.tapForTesting()
        await link.lastCall?.value
        let calls = await registry.calls
        XCTAssertEqual(calls, [.retry(page.session.id)])

        page.apply(session: PageFixtures.session(.connected))
        PageFixtures.settle(page.view)
        XCTAssertTrue(page.statusBar.isHidden)
        XCTAssertEqual(PageFixtures.frame(of: page.canvas, in: page).minY, top.maxY, accuracy: 0.5)
        link.stop()
    }

    func testConnectionStatesNeverWriteIntoTheTerminalOfARemoteThatOwnsTheScreen() throws {
        let page = PageFixtures.host(try PageFixtures.page(traits: TerminalSourceTraits(manager: .rex)), device: .iPhone)
        XCTAssertTrue(page.traits.ownsScreen)
        let terminal = page.terminalView.terminal
        let before = try (0 ..< terminal.rows).map { try terminal.rowText($0) }
        for status in [SessionStatus.connecting, .reconnecting, .disconnected, .failed, .needsUser(.target), .connected] {
            page.apply(session: PageFixtures.session(status, failure: status == .failed ? .targetGone : nil))
            XCTAssertEqual(page.statusBar.isHidden, status == .connected)
        }
        XCTAssertEqual(try (0 ..< terminal.rows).map { try terminal.rowText($0) }, before)
        XCTAssertEqual(terminal.cursorX, 0)
        XCTAssertEqual(terminal.cursorY, 0)
    }

    func testConnectAndDisconnectWriteNoMarkerIntoTheTerminalForAnySource() throws {
        for manager in [RemoteSessionManager?.none, .hc, .tmux] {
            let page = PageFixtures.host(try PageFixtures.page(traits: TerminalSourceTraits(manager: manager)), device: .iPhone)
            let terminal = page.terminalView.terminal
            let before = try (0 ..< terminal.rows).map { try terminal.rowText($0) }
            var session = PageFixtures.session(.connected)
            page.apply(session: session)
            session.status = .disconnected
            session.userDisconnected = true
            page.apply(session: session)
            XCTAssertEqual(page.statusBar.banner?.message, "Disconnected", "\(String(describing: manager))")
            XCTAssertEqual(try (0 ..< terminal.rows).map { try terminal.rowText($0) }, before, "\(String(describing: manager))")
        }
    }
}
#endif
