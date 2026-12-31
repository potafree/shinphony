#if canImport(UIKit)
import AppCore
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinVoice
import TerminalRenderer
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class KeyBarPinnedDragUIKitTests: XCTestCase {
    private final class FakeStore: KeyBarPersisting, @unchecked Sendable {
        var snapshot: KeyBarSettingsSnapshot
        init(snapshot: KeyBarSettingsSnapshot = .defaults) { self.snapshot = snapshot }
        func loadKeyBarSettings() async -> KeyBarSettingsSnapshot { snapshot }
        func saveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async { self.snapshot = snapshot }
    }

    private func makeAttachButton(theme: ShinTheme) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "paperclip"), for: .normal)
        button.tintColor = theme.textSecondary.uiColor
        button.accessibilityIdentifier = "terminal.attach"
        button.accessibilityLabel = "Attach"
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: ShinHitSize.touch),
        ])
        return button
    }

    private func mountLiveTools(on page: TerminalPageViewController, theme: ShinTheme = .appDark,
                                needsYouCount: Int = 0) -> (KeyBarSwitcherButton, UIButton, VoiceMicButton) {
        let switcher = KeyBarSwitcherButton(theme: theme)
        switcher.needsYouCount = needsYouCount
        let attach = makeAttachButton(theme: theme)
        let mic = VoiceMicButton(
            theme: theme, controller: VoiceFixtures.controller(recorder: FakeVoiceRecorder()), prominent: true)
        page.keyBar.setSwitcherButton(switcher)
        page.keyBar.setAttachButton(attach)
        page.keyBar.setVoiceButton(mic)
        return (switcher, attach, mic)
    }

    func testDefaultPinnedSwitcherVoiceEnterKeeps140ptAndPasteClearsFadeOn393pt() throws {
        let page = try PageFixtures.page(theme: .appDark)
        page.loadViewIfNeeded()
        let (switcher, attach, mic) = mountLiveTools(on: page, theme: .appDark)
        PageFixtures.host(page, device: .iPhone, theme: .dark)
        let bar = page.keyBar

        XCTAssertEqual(bar.trailingStack.arrangedSubviews, [switcher, mic, bar.returnKey] as [UIView])
        XCTAssertLessThanOrEqual(bar.trailingStack.bounds.width, 140.5)
        XCTAssertTrue(attach.isDescendant(of: bar.scrollView))
        XCTAssertEqual(bar.stack.arrangedSubviews.prefix(7).map { $0.accessibilityIdentifier ?? "" }, [
            "terminal-key-keyboard", "terminal-key-escape", "terminal-key-tab", "terminal-key-paste",
            "terminal-key-control", "terminal-key-alt", "terminal.attach"
        ])
        let paste = try XCTUnwrap(bar.key(.action(.paste)))
        let pasteFrame = paste.convert(paste.bounds, to: bar)
        XCTAssertLessThanOrEqual(pasteFrame.maxX, bar.trailingFade.frame.minX,
                                 "Paste clears trailingFade on 393 pt default layout")
        XCTAssertEqual(switcher.iconView.tintColor, ShinTheme.appDark.textSecondary.uiColor)
        XCTAssertTrue(switcher.badgeDot.isHidden)
        switcher.needsYouCount = 2
        XCTAssertFalse(switcher.badgeDot.isHidden)
        XCTAssertEqual(switcher.badgeDot.backgroundColor, ShinTheme.appDark.warning.uiColor)
    }

    func testDraggedPinnedLayoutsPreserveF1R7cAndSingleLiveButtonIdentity() throws {
        let page = try PageFixtures.page(theme: .appDark)
        page.loadViewIfNeeded()
        let (switcher, attach, mic) = mountLiveTools(on: page, theme: .appDark)
        PageFixtures.host(page, device: .iPhone, theme: .dark)
        let bar = page.keyBar

        // Dragged: Pinned = [Attach, Mic, Return], Switcher in Active Keys after Alt.
        var activeWithSwitcher = TerminalAccessoryAction.defaultActions.filter { $0 != .attach }
        activeWithSwitcher.insert(.switcher, at: 3)
        page.apply(keyBarSnapshot: KeyBarSettingsSnapshot(
            activeRawNames: activeWithSwitcher.map(\.rawValue),
            customActions: [],
            pinnedRawNames: ["attach", "voice", "enter"]))
        PageFixtures.settle(page.view)
        XCTAssertEqual(bar.trailingStack.arrangedSubviews, [attach, mic, bar.returnKey] as [UIView])
        XCTAssertTrue(switcher.isDescendant(of: bar.scrollView))
        XCTAssertLessThanOrEqual(bar.trailingStack.bounds.width, 140.5)
        let pasteFrame1 = try XCTUnwrap(bar.key(.action(.paste))).convert(try XCTUnwrap(bar.key(.action(.paste))).bounds, to: bar)
        XCTAssertLessThanOrEqual(pasteFrame1.maxX, bar.trailingFade.frame.minX)

        // Dragged: Pinned = [Mic, Return], both Switcher and Attach in scrolling bar.
        var activeWithBoth = TerminalAccessoryAction.defaultActions
        activeWithBoth.insert(.switcher, at: 3)
        page.apply(keyBarSnapshot: KeyBarSettingsSnapshot(
            activeRawNames: activeWithBoth.map(\.rawValue),
            customActions: [],
            pinnedRawNames: ["voice", "enter"]))
        PageFixtures.settle(page.view)
        XCTAssertEqual(bar.trailingStack.arrangedSubviews, [mic, bar.returnKey] as [UIView])
        XCTAssertTrue(switcher.isDescendant(of: bar.scrollView))
        XCTAssertTrue(attach.isDescendant(of: bar.scrollView))
        XCTAssertLessThanOrEqual(bar.trailingStack.bounds.width, 92.5)
        XCTAssertTrue(bar.switcherButton === switcher, "same live switcher instance")
        XCTAssertTrue(bar.attachButton === attach, "same live attach instance")
        XCTAssertTrue(bar.voiceButton === mic, "same live voice instance")
    }

    func testSettingsEditorCrossSectionDragSpillsFourthItemAndDismissesOnce() async throws {
        let store = FakeStore()
        let model = KeyBarSettingsModel()
        await model.load(from: store)
        let vc = KeyBarSettingsViewController(theme: .appLight, model: model)
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: CGSize(width: 393, height: 852), theme: .light)
        nav.view.layoutIfNeeded()

        XCTAssertEqual(vc.tableView.numberOfSections, 5)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: KeyBarSettingsViewController.Section.pinned.rawValue), 3)
        XCTAssertTrue(vc.tableView(vc.tableView, canMoveRowAt: IndexPath(row: 0, section: KeyBarSettingsViewController.Section.pinned.rawValue)))
        XCTAssertTrue(vc.tableView(vc.tableView, canMoveRowAt: IndexPath(row: 0, section: KeyBarSettingsViewController.Section.active.rawValue)))

        // Cross-section drag blocked into Available/Custom/Reset.
        let blocked = vc.tableView(
            vc.tableView,
            targetIndexPathForMoveFromRowAt: IndexPath(row: 0, section: KeyBarSettingsViewController.Section.pinned.rawValue),
            toProposedIndexPath: IndexPath(row: 0, section: KeyBarSettingsViewController.Section.available.rawValue))
        XCTAssertEqual(blocked.section, KeyBarSettingsViewController.Section.active.rawValue)

        // Drag Attach (Active row 3) into Pinned row 0 -> spills Enter to Active row 0.
        vc.tableView(
            vc.tableView,
            moveRowAt: IndexPath(row: 3, section: KeyBarSettingsViewController.Section.active.rawValue),
            to: IndexPath(row: 0, section: KeyBarSettingsViewController.Section.pinned.rawValue))
        XCTAssertEqual(model.pinnedActions, [.attach, .switcher, .voice])
        XCTAssertEqual(model.activeActions.first, .enter)

        // Done dismisses exactly once (onDone is notification only).
        var dismissCount = 0
        var doneNotified = 0
        vc.dismissSelf = { dismissCount += 1 }
        vc.onDone = { doneNotified += 1 }
        vc.triggerDoneForTesting()
        try await Task.sleep(nanoseconds: 30_000_000)
        XCTAssertEqual(dismissCount, 1)
        XCTAssertEqual(doneNotified, 1)
    }

    func testLiveSaveUpdatesMultipleOpenTerminalPagesEvenWhenOnlyPinnedChanges() async throws {
        let page1 = PageFixtures.host(try PageFixtures.page(theme: .appDark), device: .iPhone)
        let page2 = PageFixtures.host(try PageFixtures.page(theme: .appDark), device: .iPhone)
        let (s1, _, m1) = mountLiveTools(on: page1)
        let (s2, _, m2) = mountLiveTools(on: page2)
        PageFixtures.settle(page1.view)
        PageFixtures.settle(page2.view)

        let model = KeyBarSettingsModel()
        await model.load(from: FakeStore())
        // Reorder pinned ONLY (activeActions untouched!).
        XCTAssertTrue(model.movePinned(from: 2, to: 0))
        await model.save()
        PageFixtures.settle(page1.view)
        PageFixtures.settle(page2.view)

        XCTAssertEqual(page1.keyBar.trailingStack.arrangedSubviews, [page1.keyBar.returnKey, s1, m1] as [UIView])
        XCTAssertEqual(page2.keyBar.trailingStack.arrangedSubviews, [page2.keyBar.returnKey, s2, m2] as [UIView])
    }

    func testRenderKeyBarPinnedAndEditorMatrix() async throws {
        guard let directory = HostRender.outputDirectory else { return }
        let devices: [(String, CGSize, UIEdgeInsets)] = [
            ("iphone", CGSize(width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)),
            ("ipad", CGSize(width: 834, height: 1194), UIEdgeInsets(top: 24, left: 0, bottom: 20, right: 0)),
        ]
        let themes: [(String, ShinTheme, TerminalTheme, HostRender.Theme)] = [
            ("light", .appLight, .builtIn(.solarizedLight), .light),
            ("dark", .appDark, .builtIn(.shinphonyDark), .dark),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        let layouts: [(String, [TerminalAccessoryAction], [TerminalAccessoryAction], Int)] = [
            ("default-switcher", [.switcher, .voice, .enter], TerminalAccessoryAction.defaultActions, 0),
            ("default-switcher-dot", [.switcher, .voice, .enter], TerminalAccessoryAction.defaultActions, 2),
            ("dragged-attach", [.attach, .voice, .enter], [.escape, .tab, .paste, .switcher] + TerminalAccessoryAction.defaultActions.dropFirst(4), 0),
            ("dragged-mic-enter", [.voice, .enter], [.escape, .tab, .paste, .switcher, .attach] + TerminalAccessoryAction.defaultActions.dropFirst(4), 0),
        ]

        for (deviceName, size, insets) in devices {
            for (themeName, theme, termTheme, hostTheme) in themes {
                for (catName, category) in categories {
                    for (layoutName, pinned, active, needsYou) in layouts {
                        let page = try PageFixtures.page(
                            theme: theme, terminalTheme: termTheme,
                            edges: .fixed(top: Double(insets.top), bottom: Double(insets.bottom)),
                            keyBarActions: active, keyBarPinnedActions: pinned)
                        page.apply(header: TerminalR3aUIKitTests.header)
                        HostRender.host(page, size: size, theme: hostTheme, contentSizeCategory: category)
                        _ = mountLiveTools(on: page, theme: theme, needsYouCount: needsYou)
                        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
                        PageFixtures.settle(page.view)
                        let extras: [UIView] = [try PageFixtures.overlayTerminal(page), PageFixtures.freeze(page)]
                        defer { extras.forEach { $0.removeFromSuperview() } }
                        let data = try HostRender.png(of: page, size: size, theme: hostTheme, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 5000)
                        try HostRender.write(data, name: "pr2-keybar-\(layoutName)-\(deviceName)-\(themeName)-\(catName)", to: directory)
                    }
                }
            }
        }

        // Editor renders with Pinned Right + Active Keys drag handles.
        for (deviceName, size) in [("iphone", CGSize(width: 393, height: 852)), ("ipad", CGSize(width: 820, height: 760))] {
            for (themeName, theme, _, hostTheme) in themes {
                for (catName, category) in categories {
                    let model = KeyBarSettingsModel()
                    await model.load(from: FakeStore())
                    let vc = KeyBarSettingsViewController(theme: theme, model: model)
                    let nav = UINavigationController(rootViewController: vc)
                    let data = try HostRender.png(of: nav, size: size, theme: hostTheme, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 3000)
                    try HostRender.write(data, name: "pr2-editor-\(deviceName)-\(themeName)-\(catName)", to: directory)
                }
            }
        }
    }

    func testSpaceRendersCleanlyInActiveAndPinnedRightSlots() async throws {
        let space = try XCTUnwrap(TerminalAccessoryAction.byName("space"), "Issue #1039: TerminalAccessoryAction.space must exist")
        let item = KeyBarItem.action(space)
        XCTAssertEqual(item.title, "Space")
        XCTAssertEqual(item.accessibilityLabel, "Space")
        XCTAssertEqual(item.identifier, "terminal-key-space")

        // Verify Available section in KeyBarSettingsViewController lists Space.
        let model = KeyBarSettingsModel()
        await model.load(from: FakeStore())
        let editor = KeyBarSettingsViewController(theme: .appDark, model: model)
        HostRender.host(editor, size: CGSize(width: 393, height: 852), theme: .dark)
        editor.view.layoutIfNeeded()
        let spaceAvailableRow = try XCTUnwrap(model.availableActions.firstIndex(of: space))
        let cell = try XCTUnwrap(editor.tableView(
            editor.tableView,
            cellForRowAt: IndexPath(row: spaceAvailableRow, section: KeyBarSettingsViewController.Section.available.rawValue)))
        XCTAssertEqual(cell.textLabel?.text, "Space")

        // Verify TerminalKeyBarView renders Space without clipping in Active and Pinned Right slots.
        func assertSpaceKeyClean(_ key: TerminalKeyBarKey, in container: UIView, label context: String) {
            XCTAssertEqual(key.titleLabel.text, "Space", context)
            XCTAssertEqual(key.accessibilityLabel, "Space", context)
            XCTAssertEqual(key.accessibilityIdentifier, "terminal-key-space", context)
            XCTAssertGreaterThanOrEqual(key.bounds.width, 44, context)
            XCTAssertGreaterThanOrEqual(key.bounds.height, 44, context)
            let natural = key.titleLabel.intrinsicContentSize
            XCTAssertGreaterThanOrEqual(key.titleLabel.bounds.width + 0.5, natural.width, context)
            XCTAssertGreaterThanOrEqual(key.titleLabel.bounds.height + 0.5, natural.height, context)
            let inKey = key.titleLabel.convert(key.titleLabel.bounds, to: key)
            XCTAssertTrue(key.bounds.insetBy(dx: -0.5, dy: -0.5).contains(inKey), context)
            let inContainer = key.convert(key.bounds, to: container)
            XCTAssertGreaterThanOrEqual(inContainer.minX, -0.5, context)
            XCTAssertLessThanOrEqual(inContainer.maxX, container.bounds.width + 0.5, context)
        }

        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        for (catName, category) in categories {
            // 1. Space in Active scrolling row (at front so visible without scrolling)
            let activePage = try PageFixtures.page(
                theme: .appDark,
                terminalTheme: .builtIn(.shinphonyDark),
                edges: .fixed(top: 59, bottom: 34),
                keyBarActions: [space] + TerminalAccessoryAction.defaultActions,
                keyBarPinnedActions: [.switcher, .voice, .enter])
            activePage.apply(header: TerminalR3aUIKitTests.header)
            HostRender.host(activePage, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: category)
            _ = mountLiveTools(on: activePage, theme: .appDark)
            activePage.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            PageFixtures.settle(activePage.view)
            let activeKey = try XCTUnwrap(activePage.keyBar.key(item))
            XCTAssertTrue(activePage.keyBar.keys.contains(activeKey))
            assertSpaceKeyClean(activeKey, in: activePage.keyBar.stack, label: "active-\(catName)")

            // 2. Space in Pinned Right slot
            let pinnedPage = try PageFixtures.page(
                theme: .appDark,
                terminalTheme: .builtIn(.shinphonyDark),
                edges: .fixed(top: 59, bottom: 34),
                keyBarActions: TerminalAccessoryAction.defaultActions,
                keyBarPinnedActions: [.voice, space, .enter])
            pinnedPage.apply(header: TerminalR3aUIKitTests.header)
            HostRender.host(pinnedPage, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: category)
            _ = mountLiveTools(on: pinnedPage, theme: .appDark)
            pinnedPage.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
            PageFixtures.settle(pinnedPage.view)
            let pinnedKey = try XCTUnwrap(pinnedPage.keyBar.key(item))
            XCTAssertTrue(pinnedPage.keyBar.pinnedKeys.contains(pinnedKey))
            XCTAssertEqual(pinnedPage.keyBar.trailingStack.arrangedSubviews.count, 3)
            assertSpaceKeyClean(pinnedKey, in: pinnedPage.keyBar.trailingStack, label: "pinned-\(catName)")

            if let directory = HostRender.outputDirectory {
                for (slotName, page) in [("active", activePage), ("pinned", pinnedPage)] {
                    let extras: [UIView] = [try PageFixtures.overlayTerminal(page), PageFixtures.freeze(page)]
                    defer { extras.forEach { $0.removeFromSuperview() } }
                    let data = try HostRender.png(of: page, size: CGSize(width: 393, height: 852), theme: .dark, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 5000)
                    try HostRender.write(data, name: "s1039-keybar-space-\(slotName)-iphone-dark-\(catName)", to: directory)
                }
            }
        }
    }
}
#endif
