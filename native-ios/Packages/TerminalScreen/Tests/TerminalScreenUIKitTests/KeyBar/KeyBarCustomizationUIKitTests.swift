#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class KeyBarCustomizationUIKitTests: XCTestCase {
    final class FakeStore: KeyBarPersisting, @unchecked Sendable {
        var snapshot: KeyBarSettingsSnapshot
        init(snapshot: KeyBarSettingsSnapshot = KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue), customActions: [])) {
            self.snapshot = snapshot
        }
        func loadKeyBarSettings() async -> KeyBarSettingsSnapshot { snapshot }
        func saveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async { self.snapshot = snapshot }
    }

    private func makeModel(_ snapshot: KeyBarSettingsSnapshot? = nil) async -> KeyBarSettingsModel {
        let store = FakeStore(snapshot: snapshot ?? KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue), customActions: []))
        let model = KeyBarSettingsModel()
        await model.load(from: store)
        return model
    }

    /// #906 PR 3: a custom action's name is a display name; its text is shell input, so it keeps the terminal bucket.
    func testCustomActionEditorFieldsKeepTheirKeyboardBuckets() async throws {
        let model = await makeModel()
        let editor = CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: nil)
        editor.loadViewIfNeeded()
        XCTAssertEqual(editor.nameField.textInputContextIdentifier, "net.potafree.shinphony.input.general")
        XCTAssertEqual(editor.textField.textInputContextIdentifier, "net.potafree.shinphony.input.terminal")
        XCTAssertEqual(editor.textField.keyboardType, .default)
    }

    func testEditScreenShowsSectionsAndReorderControls() async throws {
        let model = await makeModel()
        let vc = KeyBarSettingsViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()
        XCTAssertEqual(vc.tableView.numberOfSections, KeyBarSettingsViewController.Section.allCases.count)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: KeyBarSettingsViewController.Section.pinned.rawValue), model.pinnedActions.count)
        XCTAssertEqual(vc.tableView.numberOfRows(inSection: KeyBarSettingsViewController.Section.active.rawValue), model.activeActions.count)
        XCTAssertTrue(vc.tableView.isEditing)
        XCTAssertNotNil(vc.navigationItem.rightBarButtonItem)
        XCTAssertEqual(vc.tableView.style, .insetGrouped)
    }

    /// NR-98d: on the simulator the key bar editor came up blank: its table had only inequality width constraints,
    /// so Auto Layout was free to give it no width. The table fills the sheet's width.
    func testEditScreenAndActionEditorTablesHaveAnUnambiguousFullWidth() async throws {
        let model = await makeModel()
        let size = HostRender.Device.iPhone.size
        for vc in [KeyBarSettingsViewController(theme: .shinphonyDark, model: model) as UIViewController,
                   CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: nil)] {
            _ = HostRender.host(vc, size: size, theme: .dark)
            vc.view.layoutIfNeeded()
            let table = try XCTUnwrap(vc.view.subviews.compactMap { $0 as? UITableView }.first)
            XCTAssertFalse(table.hasAmbiguousLayout, "\(type(of: vc)) table width is ambiguous")
            // F4 (B5): the inset-grouped margins are the only side inset on the phone.
            XCTAssertEqual(table.frame.width, size.width, accuracy: 0.5, "\(type(of: vc))")
        }
    }

    func testEditScreenDeleteOfRequiredKeyIsRefused() async throws {
        let model = await makeModel()
        let vc = KeyBarSettingsViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let tmuxRow = try XCTUnwrap(model.activeActions.firstIndex(of: .tmux))
        XCTAssertEqual(vc.tableView(vc.tableView, editingStyleForRowAt: IndexPath(row: tmuxRow, section: KeyBarSettingsViewController.Section.active.rawValue)), .none)
        let escapeRow = try XCTUnwrap(model.activeActions.firstIndex(of: .escape))
        XCTAssertEqual(vc.tableView(vc.tableView, editingStyleForRowAt: IndexPath(row: escapeRow, section: KeyBarSettingsViewController.Section.active.rawValue)), .delete)
    }

    func testCustomActionEditorShowsInlineReasonForInvalidName() async throws {
        let model = await makeModel()
        let editor = CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: nil)
        _ = HostRender.host(editor, size: HostRender.Device.iPhone.size, theme: .dark)
        editor.nameField.text = ""
        editor.textField.text = "ls"
        editor.saveTapped()
        XCTAssertTrue(model.customActions.isEmpty)
        XCTAssertNotNil(editor.reasonLabel.text)
        XCTAssertFalse(editor.reasonLabel.text?.isEmpty ?? true)
    }

    func testCustomActionEditorSavesTextMacroThroughModel() async throws {
        let model = await makeModel()
        let editor = CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: nil)
        _ = HostRender.host(editor, size: HostRender.Device.iPhone.size, theme: .dark)
        editor.nameField.text = "Deploy"
        editor.textField.text = "make deploy"
        editor.saveTapped()
        XCTAssertEqual(model.customActions.first?.label, "Deploy")
        XCTAssertEqual(model.customActions.first?.inputText, "make deploy")
    }

    func testLongCustomLabelRowStillLayoutsOnNarrowPhone() async throws {
        let long = "Run deployment with extended production diagnostics"
        let store = FakeStore(snapshot: KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue),
            customActions: [.init(label: long, text: "make deploy-production-with-diagnostics")]))
        let model = KeyBarSettingsModel()
        await model.load(from: store)
        let vc = KeyBarSettingsViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(vc, size: CGSize(width: 360, height: 720), theme: .dark)
        vc.view.layoutIfNeeded()
        let customSection = KeyBarSettingsViewController.Section.custom.rawValue
        XCTAssertGreaterThan(vc.tableView.numberOfRows(inSection: customSection), 0)
        let cell = try XCTUnwrap(vc.tableView(vc.tableView, cellForRowAt: IndexPath(row: 0, section: customSection)))
        XCTAssertEqual(cell.textLabel?.numberOfLines, 0)
        XCTAssertEqual(cell.detailTextLabel?.text, model.customActions[0].detail)
        XCTAssertGreaterThan(vc.tableView.rectForRow(at: IndexPath(row: 0, section: customSection)).height, 44)
        XCTAssertTrue(NSString(string: long).length > 0)
    }

    func testLiveKeyBarUpdatesAfterSaveWithoutRelaunch() async throws {
        let page = try PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let before = page.keyBar.items
        let model = await makeModel()
        XCTAssertTrue(model.removeActive(.escape))
        _ = model.addCustom(.init(label: "Deploy", text: "make deploy"))
        await model.save()
        let after = page.keyBar.items
        XCTAssertNotEqual(before, after)
        XCTAssertFalse(after.contains(.action(.escape)))
        XCTAssertTrue(after.contains { if case .custom = $0 { return true }; return false })
    }

    /// #740: the keyboard key is part of the bar, not a key the user can remove or reorder.
    func testKeyboardKeyIsNotCustomizable() async throws {
        let page = try PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        let keyboard = try XCTUnwrap(page.keyBar.keyboardButton)
        let model = await makeModel()
        XCTAssertTrue(model.removeActive(.escape))
        await model.save()
        XCTAssertTrue(page.keyBar.keyboardButton === keyboard, "a saved layout does not rebuild the keyboard key")
        XCTAssertTrue(page.keyBar.stack.arrangedSubviews.first === keyboard)
        page.keyBar.setItems([])
        XCTAssertTrue(page.keyBar.stack.arrangedSubviews.first === keyboard, "it stays with no keys at all")
        XCTAssertFalse(page.keyBar.items.contains { $0.identifier == "terminal-key-keyboard" })
        XCTAssertFalse(model.snapshot.activeRawNames.contains { $0.lowercased().contains("keyboard") })
    }

    func testKeyBarCustomizeButtonIsAtTheEndAndFires() async throws {
        let page = try PageFixtures.host(try PageFixtures.page(), device: .iPhone)
        var fired = false
        page.onCustomizeKeyBar = { fired = true }
        page.view.layoutIfNeeded()
        XCTAssertNotNil(page.keyBar.customizeButton)
        page.keyBar.customizeButton?.sendActions(for: .touchUpInside)
        XCTAssertTrue(fired)
        XCTAssertEqual(page.keyBar.customizeButton?.accessibilityLabel, "Customize key bar")
        XCTAssertEqual(page.keyBar.stack.arrangedSubviews.last, page.keyBar.customizeButton, "at the end of the scrolling keys")
    }

    func testPerfOpeningEditScreenFirstLayoutWithin50ms() async throws {
        try perfBudgetGate()
        let pinned = Set(TerminalAccessoryAction.defaultPinnedActions)
        let active = Array(TerminalAccessoryAction.allCases.filter { $0 != .commandModifier && !pinned.contains($0) }.prefix(28))
        let customs = (0..<20).map { TerminalCustomAction(label: "Custom \($0)", text: "echo \($0)") }
        let model = KeyBarSettingsModel()
        model.apply(snapshot: KeyBarSettingsSnapshot(activeRawNames: active.map(\.rawValue), customActions: customs))
        var best = Double.greatestFiniteMagnitude
        for _ in 0..<5 {
            let start = Date()
            let vc = KeyBarSettingsViewController(theme: .shinphonyDark, model: model)
            _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
            vc.view.layoutIfNeeded()
            best = min(best, Date().timeIntervalSince(start) * 1000)
        }
        print(String(format: "PERF_BUDGET name=keybar-edit-open-first-layout best_ms=%.3f budget_ms=50 active=28 custom=20", best))
        XCTAssertLessThanOrEqual(best, 50)
    }

    func testEditorSaveDisabledWhileInvalidAndCancelPresent() async throws {
        let model = await makeModel()
        let editor = CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: nil)
        _ = HostRender.host(editor, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertFalse(editor.isSaveEnabled)
        XCTAssertNotNil(editor.navigationItem.leftBarButtonItem)
        editor.nameField.text = "Deploy"
        editor.textField.text = "make deploy"
        editor.fieldsChangedForTesting()
        XCTAssertTrue(editor.isSaveEnabled)
        editor.nameField.text = ""
        editor.fieldsChangedForTesting()
        XCTAssertFalse(editor.isSaveEnabled)
    }

    func testEditScreenTitleIsKeyBarWithDone() async throws {
        let model = await makeModel()
        let vc = KeyBarSettingsViewController(theme: .shinphonyDark, model: model)
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        XCTAssertEqual(vc.title, "Key Bar")
        XCTAssertEqual(vc.navigationItem.largeTitleDisplayMode, .always)
        XCTAssertNotNil(vc.navigationItem.rightBarButtonItem)
    }

    private func barTitle(_ item: UIBarButtonItem?, fallback: String) -> String {
        guard let item, let title = item.title, !title.isEmpty else { return fallback }
        return title
    }

    private func wrapInNavigationChrome(
        _ vc: UIViewController, theme: ShinTheme, device: HostRender.Device
    ) -> UIViewController {
        vc.loadViewIfNeeded()
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let safeTop = PageFixtures.safeArea(device).top
        let large = vc.navigationItem.largeTitleDisplayMode == .always
        let header = UIView()
        header.backgroundColor = theme.frame.uiColor
        header.translatesAutoresizingMaskIntoConstraints = false
        header.accessibilityIdentifier = "render.navbar"
        container.view.addSubview(header)
        let title = UILabel()
        title.text = vc.title
        title.textColor = theme.text.uiColor
        title.font = ShinTypography.font(for: large ? .pageTitle : .body)
        title.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(title)
        func chromeButton(_ item: UIBarButtonItem?, enabled: Bool, fallback: String = "") -> UIButton {
            let button = UIButton(type: .system)
            button.setTitle(barTitle(item, fallback: fallback), for: .normal)
            button.setTitleColor(enabled ? theme.accent.uiColor : theme.accent.withAlpha(0.35).uiColor, for: .normal)
            button.titleLabel?.font = ShinTypography.font(for: .body)
            button.isEnabled = enabled
            button.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(button)
            return button
        }
        let leftItem = vc.navigationItem.leftBarButtonItem
        let left = chromeButton(leftItem, enabled: true, fallback: "Edit")
        left.isHidden = leftItem == nil
        let rights = (vc.navigationItem.rightBarButtonItems ?? [vc.navigationItem.rightBarButtonItem].compactMap { $0 })
            .map { chromeButton($0, enabled: $0.isEnabled, fallback: "+") }
        let hairline = UIView()
        hairline.backgroundColor = theme.hairline.uiColor
        hairline.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(hairline)
        container.addChild(vc)
        vc.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(vc.view)
        vc.didMove(toParent: container)
        var constraints: [NSLayoutConstraint] = [
            header.topAnchor.constraint(equalTo: container.view.topAnchor),
            header.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: safeTop + (large ? 92 : 44)),
            left.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
            hairline.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            hairline.heightAnchor.constraint(equalToConstant: 1),
            vc.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            vc.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            vc.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            vc.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor)
        ]
        if large {
            constraints.append(contentsOf: [
                title.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
                title.bottomAnchor.constraint(equalTo: hairline.topAnchor, constant: -8),
                left.topAnchor.constraint(equalTo: header.topAnchor, constant: safeTop + 6)
            ])
        } else {
            constraints.append(contentsOf: [
                title.centerXAnchor.constraint(equalTo: header.centerXAnchor),
                title.centerYAnchor.constraint(equalTo: header.centerYAnchor),
                left.centerYAnchor.constraint(equalTo: header.centerYAnchor)
            ])
        }
        var trailing = header.trailingAnchor
        for button in rights.reversed() {
            constraints.append(button.trailingAnchor.constraint(equalTo: trailing, constant: button === rights.last ? -16 : -12))
            constraints.append(button.centerYAnchor.constraint(
                equalTo: large ? header.topAnchor : header.centerYAnchor, constant: large ? safeTop + 20 : 0))
            trailing = button.leadingAnchor
        }
        NSLayoutConstraint.activate(constraints)
        return container
    }

    private func renderInNavigation(
        _ vc: UIViewController, device: HostRender.Device, theme: ShinTheme, hostTheme: HostRender.Theme, name: String
    ) throws -> String {
        let container = wrapInNavigationChrome(vc, theme: theme, device: device)
        _ = HostRender.host(container, size: device.size, theme: hostTheme)
        container.view.layoutIfNeeded()
        return try write(HostRender.png(of: container, size: device.size, theme: hostTheme), name: name)
    }

    func testHostRendersKeyBarCustomization() async throws {
        let model = await makeModel(KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue),
            customActions: [
                .init(label: "Deploy", text: "make deploy", appendEnter: true),
                .init(label: "Reverse search", kind: .shortcut, shortcutKey: .r),
                .init(label: "Paste token", kind: .paste)
            ]))
        var written: [String] = []
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
            for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                written.append(try renderInNavigation(
                    KeyBarSettingsViewController(theme: theme, model: model),
                    device: device, theme: theme, hostTheme: hostTheme, name: "nr50-edit-\(device.name)-\(themeName)"))
                written.append(try renderInNavigation(
                    CustomActionEditorViewController(theme: theme, model: model, existing: nil),
                    device: device, theme: theme, hostTheme: hostTheme, name: "nr50-sheet-\(device.name)-\(themeName)"))
            }
        }
        XCTAssertEqual(written.count, 8)
    }

    func testHostRendersEditScreenScrolledToCustomAndReset() async throws {
        let model = await makeModel(KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue),
            customActions: [
                .init(label: "Deploy", text: "make deploy", appendEnter: true),
                .init(label: "Paste token", kind: .paste)
            ]))
        var written: [String] = []
        for (themeName, theme, hostTheme) in [("dark", ShinTheme.shinphonyDark, HostRender.Theme.dark),
                                              ("light", ShinTheme.solarizedLight, HostRender.Theme.light)] {
            let edit = KeyBarSettingsViewController(theme: theme, model: model)
            let container = wrapInNavigationChrome(edit, theme: theme, device: .iPhone)
            _ = HostRender.host(container, size: HostRender.Device.iPhone.size, theme: hostTheme)
            edit.tableView.layoutIfNeeded()
            for section in 0..<edit.tableView.numberOfSections {
                _ = edit.tableView.rectForHeader(inSection: section)
                _ = edit.tableView.rectForFooter(inSection: section)
                for row in 0..<edit.tableView.numberOfRows(inSection: section) {
                    _ = edit.tableView.rectForRow(at: IndexPath(row: row, section: section))
                }
            }
            edit.tableView.layoutIfNeeded()
            let resetBottom = edit.tableView.rectForRow(at: IndexPath(row: 0, section: KeyBarSettingsViewController.Section.reset.rawValue)).maxY
            edit.tableView.setContentOffset(
                CGPoint(x: 0, y: resetBottom - edit.tableView.bounds.height), animated: false)
            container.view.layoutIfNeeded()
            edit.tableView.layoutIfNeeded()
            let name = "nr50-edit-bottom-iphone-\(themeName)"
            written.append(try write(
                HostRender.png(of: container, size: HostRender.Device.iPhone.size, theme: hostTheme), name: name))
        }
        XCTAssertEqual(written.count, 2)
    }

    func testHostRendersShortcutSheetVariant() async throws {
        let model = await makeModel()
        let existing = TerminalCustomAction(label: "Reverse search", kind: .shortcut, shortcutKey: .r)
        let name = try renderInNavigation(
            CustomActionEditorViewController(theme: .shinphonyDark, model: model, existing: existing),
            device: .iPhone, theme: .shinphonyDark, hostTheme: .dark, name: "nr50-sheet-shortcut-iphone-dark")
        XCTAssertEqual(name, "nr50-sheet-shortcut-iphone-dark")
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }
}

private func perfBudgetGate() throws {
#if os(macOS) || targetEnvironment(macCatalyst)
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
#endif
}

#endif
