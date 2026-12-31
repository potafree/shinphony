import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import TerminalScreen

@MainActor
final class KeyBarSettingsModelTests: XCTestCase {
    final class FakeStore: KeyBarPersisting, @unchecked Sendable {
        var snapshot: KeyBarSettingsSnapshot
        private(set) var saves: [KeyBarSettingsSnapshot] = []
        init(snapshot: KeyBarSettingsSnapshot = KeyBarSettingsSnapshot(
            activeRawNames: TerminalAccessoryAction.defaultActions.map(\.rawValue), customActions: [])) {
            self.snapshot = snapshot
        }
        func loadKeyBarSettings() async -> KeyBarSettingsSnapshot { snapshot }
        func saveKeyBarSettings(_ snapshot: KeyBarSettingsSnapshot) async {
            self.snapshot = snapshot
            saves.append(snapshot)
        }
    }

    private func loadedModel(_ store: FakeStore = FakeStore()) async -> (KeyBarSettingsModel, FakeStore) {
        let model = KeyBarSettingsModel()
        await model.load(from: store)
        return (model, store)
    }

    /// F1 (#751): a stored list that is exactly the old default order was never arranged by the person (the Flutter
    /// app wrote it on reset), so it follows the new default; any other stored order is kept as it is.
    func testAStoredOldDefaultFollowsTheNewDefaultAndAnyOtherOrderIsKept() {
        let oldDefault = ["tmux", "pageUp", "pageDown", "escape", "tab", "arrowUp", "arrowDown", "arrowLeft",
                          "arrowRight", "backspace", "ctrlC", "ctrlD", "ctrlZ", "paste", "ctrlL", "home", "end"]
        XCTAssertEqual(KeyBarSettingsSnapshot.stored(rawNames: oldDefault, customActions: []).activeRawNames,
                       TerminalAccessoryAction.defaultActions.map(\.rawValue))
        XCTAssertEqual(Array(TerminalAccessoryAction.defaultActions.prefix(4)), [.escape, .tab, .paste, .attach])
        XCTAssertEqual(Set(TerminalAccessoryAction.defaultActions.map(\.rawValue)), Set(oldDefault + ["attach"]), "same keys plus Attach")

        var arranged = oldDefault
        arranged.swapAt(3, 13)
        XCTAssertEqual(KeyBarSettingsSnapshot.stored(rawNames: arranged, customActions: []).activeRawNames, arranged)
        let withUnknown = oldDefault + ["futureKey"]
        XCTAssertEqual(KeyBarSettingsSnapshot.stored(rawNames: withUnknown, customActions: []).activeRawNames, withUnknown)
    }

    /// #776 P2: a bar migrated from the older app keeps the `commandModifier` item (the person does not arrange
    /// it), so the exact-match promotion missed it and Paste stayed at slot 14. It must still promote while keeping
    /// the modifier, unknown names and the custom actions.
    func testAMigratedLegacyBarWithTheCommandModifierStillPromotesPaste() {
        let legacy = TerminalAccessoryAction.legacyDefaultActions.map(\.rawValue)
        let migrated = legacy + [TerminalAccessoryAction.commandModifier.rawValue]
        let custom = TerminalCustomAction(label: "Deploy", text: "make deploy")
        let snapshot = KeyBarSettingsSnapshot.stored(rawNames: migrated, customActions: [custom])
        XCTAssertEqual(Array(snapshot.activeActions.prefix(4)), [.escape, .tab, .paste, .attach])
        XCTAssertEqual(snapshot.activeRawNames.count, migrated.count + 1)
        XCTAssertTrue(snapshot.activeRawNames.contains(TerminalAccessoryAction.commandModifier.rawValue))
        XCTAssertEqual(snapshot.customActions.map(\.label), ["Deploy"])
    }

    /// A name a newer build wrote (NR-09 raw strings) means the list is not a stock legacy default (F1): it is kept
    /// untouched, unknown name included.
    func testABarWithANewerBuildsKeyIsLeftAsIs() {
        let legacy = TerminalAccessoryAction.legacyDefaultActions.map(\.rawValue)
        let snapshot = KeyBarSettingsSnapshot.stored(rawNames: legacy + ["futureKey"], customActions: [])
        XCTAssertEqual(snapshot.activeRawNames, legacy + ["futureKey"])
    }

    /// A person who deliberately moved Paste elsewhere keeps that order, even with the modifier present.
    func testAnExplicitlyReorderedPasteIsRespected() {
        var arranged = TerminalAccessoryAction.legacyDefaultActions.map(\.rawValue)
        arranged.swapAt(0, 13) // Paste to the front, tmux to slot 14
        arranged.append(TerminalAccessoryAction.commandModifier.rawValue)
        XCTAssertEqual(KeyBarSettingsSnapshot.stored(rawNames: arranged, customActions: []).activeRawNames, arranged)
    }

    func testReorderActivePersists() async {
        let (model, store) = await loadedModel()
        let first = model.activeActions[5]
        model.moveActive(from: 5, to: 1)
        await model.save()
        XCTAssertEqual(store.saves.last?.activeRawNames.compactMap(TerminalAccessoryAction.byName).first,
                       model.activeActions.first)
        XCTAssertEqual(model.activeActions[1], first)
        XCTAssertEqual(store.saves.last?.activeRawNames.count, model.activeActions.count)
    }

    func testDialogReordersSystemActionsAndSaves() async {
        let (model, store) = await loadedModel()
        model.moveActive(from: 0, to: 3)
        await model.save()
        XCTAssertEqual(store.snapshot.activeRawNames.compactMap(TerminalAccessoryAction.byName),
                       model.activeActions)
    }

    func testAddAvailableKeyPersists() async {
        let (model, store) = await loadedModel()
        XCTAssertTrue(model.availableActions.contains(.f1))
        XCTAssertTrue(model.addAvailable(.f1))
        XCTAssertFalse(model.availableActions.contains(.f1))
        await model.save()
        XCTAssertTrue(store.snapshot.activeRawNames.contains("f1"))
    }

    func testRemoveActiveKeyPersists() async {
        let (model, store) = await loadedModel()
        XCTAssertTrue(model.removeActive(.escape))
        await model.save()
        XCTAssertFalse(store.snapshot.activeRawNames.contains("escape"))
        XCTAssertFalse(model.activeActions.contains(.escape))
    }

    func testLimit28Enforced() async {
        let pinned = Set(TerminalAccessoryAction.defaultPinnedActions)
        let all = Array(TerminalAccessoryAction.allCases.filter { $0 != .commandModifier && !pinned.contains($0) }.prefix(28))
        let store = FakeStore(snapshot: KeyBarSettingsSnapshot(
            activeRawNames: all.map(\.rawValue), customActions: []))
        let (model, _) = await loadedModel(store)
        XCTAssertEqual(model.activeActions.count, 28)
        XCTAssertFalse(model.canAddMore)
        let remaining = Array(TerminalAccessoryAction.allCases.filter { !all.contains($0) && !pinned.contains($0) && $0 != .commandModifier })
        for action in remaining { XCTAssertFalse(model.addAvailable(action)) }
        let reason = model.addCustom(.init(label: "Blocked", text: "blocked"))
        XCTAssertNotNil(reason)
        XCTAssertTrue(model.customActions.isEmpty)
    }

    func testDialogEnforcesActiveToolbarItemLimit() async {
        await testLimit28Enforced()
    }

    func testRequiredDefaultsCannotBeRemoved() async {
        let (model, _) = await loadedModel()
        for action in TerminalAccessoryAction.requiredDefaultActions {
            XCTAssertFalse(model.removeActive(action), "\(action.label) is required")
            XCTAssertTrue(model.activeActions.contains(action))
        }
    }

    func testResetRestoresDefaultsAndClearsCustom() async {
        let (model, store) = await loadedModel()
        _ = model.addCustom(.init(label: "Deploy", text: "make deploy", appendEnter: true))
        XCTAssertTrue(model.addAvailable(.f2))
        model.reset()
        XCTAssertEqual(model.activeActions, TerminalAccessoryAction.defaultActions)
        XCTAssertTrue(model.customActions.isEmpty)
        await model.save()
        XCTAssertEqual(store.snapshot.activeRawNames,
                       TerminalAccessoryAction.defaultActions.map(\.rawValue))
        XCTAssertTrue(store.snapshot.customActions.isEmpty)
    }

    func testDialogResetsFullToolbarLayout() async {
        await testResetRestoresDefaultsAndClearsCustom()
    }

    func testCustomTextMacroAddEditDelete() async {
        let (model, store) = await loadedModel()
        let added = TerminalCustomAction(label: "Deploy", text: "make deploy", appendEnter: true)
        XCTAssertNil(model.addCustom(added))
        XCTAssertEqual(model.customActions.first?.inputText, "make deploy\r")
        guard let id = model.customActions.first?.id else { return XCTFail("no custom action") }
        var edited = added
        edited.id = id
        edited.label = "Ship"
        edited.text = "make ship"
        XCTAssertNil(model.updateCustom(edited))
        XCTAssertEqual(model.customActions.first?.label, "Ship")
        await model.save()
        XCTAssertEqual(store.snapshot.customActions.first?.label, "Ship")
        XCTAssertTrue(model.deleteCustom(id: id))
        XCTAssertTrue(model.customActions.isEmpty)
    }

    func testDialogAddsAndSavesTextMacros() async {
        let (model, store) = await loadedModel()
        XCTAssertNil(model.addCustom(.init(label: "Deploy", text: "make deploy", appendEnter: true)))
        await model.save()
        XCTAssertEqual(store.snapshot.customActions.count, 1)
        XCTAssertEqual(store.snapshot.customActions.single.inputText, "make deploy\r")
    }

    func testCustomShortcutAddEditDelete() async {
        let (model, _) = await loadedModel()
        let shortcut = TerminalCustomAction(label: "Reverse search", kind: .shortcut,
                                             shortcutKey: .r)
        XCTAssertNil(model.addCustom(shortcut))
        XCTAssertEqual(model.customActions.first?.detail, "Ctrl+R")
        XCTAssertEqual(model.customActions.first?.inputText, "\u{12}")
        guard let id = model.customActions.first?.id else { return XCTFail("no custom action") }
        var edited = shortcut
        edited.id = id
        edited.shortcutKey = .k
        edited.shortcutModifiers = TerminalShortcutModifiers(control: true, alt: true)
        XCTAssertNil(model.updateCustom(edited))
        XCTAssertEqual(model.customActions.first?.detail, "Ctrl+Alt+K")
        XCTAssertTrue(model.deleteCustom(id: id))
    }

    func testDialogAddsAndSavesShortcutActions() async {
        let (model, store) = await loadedModel()
        XCTAssertNil(model.addCustom(.init(label: "Reverse search", kind: .shortcut, shortcutKey: .r)))
        await model.save()
        XCTAssertEqual(store.snapshot.customActions.single.detail, "Ctrl+R")
        XCTAssertEqual(store.snapshot.customActions.single.inputText, "\u{12}")
    }

    func testCustomPasteAddEditDelete() async {
        let (model, _) = await loadedModel()
        let paste = TerminalCustomAction(label: "Paste token", kind: .paste)
        XCTAssertNil(model.addCustom(paste))
        XCTAssertEqual(model.customActions.first?.kind, .paste)
        XCTAssertTrue(model.customActions.first?.isRunnable == true)
        guard let id = model.customActions.first?.id else { return XCTFail("no custom action") }
        var edited = paste
        edited.id = id
        edited.label = "Paste password"
        XCTAssertNil(model.updateCustom(edited))
        XCTAssertEqual(model.customActions.first?.label, "Paste password")
        XCTAssertTrue(model.deleteCustom(id: id))
    }

    func testDialogAddsAndSavesPasteActions() async {
        let (model, store) = await loadedModel()
        XCTAssertNil(model.addCustom(.init(label: "Paste token", kind: .paste)))
        await model.save()
        XCTAssertEqual(store.snapshot.customActions.single.kind, .paste)
        XCTAssertTrue(store.snapshot.customActions.single.isRunnable)
    }

    func testReorderCustomPersists() async {
        let (model, store) = await loadedModel()
        _ = model.addCustom(.init(label: "One", text: "1"))
        _ = model.addCustom(.init(label: "Two", text: "2"))
        model.moveCustom(from: 1, to: 0)
        await model.save()
        XCTAssertEqual(model.customActions.map(\.label), ["Two", "One"])
        XCTAssertEqual(store.snapshot.customActions.map(\.label), ["Two", "One"])
    }

    func testDialogReordersCustomActions() async {
        await testReorderCustomPersists()
    }

    func testInvalidCustomRejectedWithReasonEmptyName() async {
        let (model, _) = await loadedModel()
        let reason = model.addCustom(.init(label: "  ", text: "ls"))
        XCTAssertNotNil(reason)
        XCTAssertTrue(reason?.lowercased().contains("name") == true)
        XCTAssertTrue(model.customActions.isEmpty)
    }

    func testInvalidCustomRejectedWithReasonEmptyTextAndLongName() async {
        let (model, _) = await loadedModel()
        XCTAssertNotNil(model.addCustom(.init(label: "Empty", text: "")))
        let longReason = model.addCustom(.init(
            label: String(repeating: "x", count: TerminalCustomAction.maxLabelLength + 1), text: "ls"))
        XCTAssertNotNil(longReason)
        XCTAssertTrue(model.customActions.isEmpty)
        let full = (0..<TerminalCustomAction.maxCustomActions).map {
            TerminalCustomAction(label: "C\($0)", kind: .paste)
        }
        XCTAssertNotNil(KeyBarSettingsModel.validationReason(
            for: .init(label: "Extra", kind: .paste), existingCount: full.count, totalCount: 0))
    }

    func testUnknownActionNamesSurviveWriteBack() async {
        let store = FakeStore(snapshot: KeyBarSettingsSnapshot(
            activeRawNames: ["escape", "futureKey9000", "tab", "tmux", "pageUp", "pageDown"],
            customActions: []))
        let (model, _) = await loadedModel(store)
        XCTAssertTrue(model.addAvailable(.f1))
        await model.save()
        XCTAssertTrue(store.snapshot.activeRawNames.contains("futureKey9000"))
        XCTAssertEqual(store.snapshot.activeRawNames.first, "escape")
    }

    func testLiveBarItemsUpdateAfterSave() async {
        let (model, _) = await loadedModel()
        _ = model.addCustom(.init(label: "Deploy", text: "make deploy"))
        let before = KeyBarItem.bar(actions: model.activeActions, customActions: [])
        await model.save()
        let after = KeyBarItem.bar(actions: model.activeActions, customActions: model.customActions)
        XCTAssertNotEqual(before, after)
        XCTAssertTrue(after.contains(.custom(id: model.customActions[0].id, label: "Deploy")))
        XCTAssertTrue(after.contains(.action(.tmux)))
    }

    func testAvailableExcludesActiveAndCommandModifier() async {
        let (model, _) = await loadedModel()
        for action in model.activeActions {
            XCTAssertFalse(model.availableActions.contains(action))
        }
        for action in model.pinnedActions {
            XCTAssertFalse(model.availableActions.contains(action))
        }
        XCTAssertFalse(model.availableActions.contains(.commandModifier))
        XCTAssertFalse(model.addAvailable(.commandModifier))
    }

    func testPinnedActionsDefaultOrderAndCrossSectionSpillToActiveFront() async {
        let (model, store) = await loadedModel()
        XCTAssertEqual(model.pinnedActions, [.switcher, .voice, .enter])
        XCTAssertEqual(Array(model.activeActions.prefix(4)), [.escape, .tab, .paste, .attach])
        XCTAssertTrue(Set(model.pinnedActions).isDisjoint(with: Set(model.activeActions)))

        // Dragging a 4th item (.attach at index 3) into Pinned Right at index 0 spills trailing (.enter) to Active[0].
        XCTAssertTrue(model.moveBetweenPinnedAndActive(fromSection: .active, fromIndex: 3, toSection: .pinned, toIndex: 0))
        XCTAssertEqual(model.pinnedActions, [.attach, .switcher, .voice])
        XCTAssertEqual(model.activeActions.first, .enter)
        XCTAssertFalse(model.activeActions.contains(.attach))
        XCTAssertTrue(Set(model.pinnedActions).isDisjoint(with: Set(model.activeActions)))

        // Dragging .switcher from Pinned Right back to Active[2] leaves 2 pinned items and puts .switcher at Active[2].
        XCTAssertTrue(model.moveBetweenPinnedAndActive(fromSection: .pinned, fromIndex: 1, toSection: .active, toIndex: 2))
        XCTAssertEqual(model.pinnedActions, [.attach, .voice])
        XCTAssertEqual(model.activeActions[2], .switcher)
        await model.save()
        XCTAssertEqual(store.snapshot.pinnedRawNames, ["attach", "voice"])
    }

    func testReorderPinnedAndRemovePinnedToAvailableNeverLosesItem() async {
        let (model, store) = await loadedModel()
        XCTAssertTrue(model.movePinned(from: 2, to: 0))
        XCTAssertEqual(model.pinnedActions, [.enter, .switcher, .voice])

        // Removing a pinned action moves it to Available (not lost) and leaves required actions protected if pinned.
        XCTAssertTrue(model.removePinned(at: 1))
        XCTAssertEqual(model.pinnedActions, [.enter, .voice])
        XCTAssertTrue(model.availableActions.contains(.switcher))
        XCTAssertTrue(model.addToPinned(.switcher))
        XCTAssertEqual(model.pinnedActions, [.enter, .voice, .switcher])
        XCTAssertFalse(model.availableActions.contains(.switcher))

        await model.save()
        XCTAssertEqual(store.snapshot.pinnedRawNames, ["enter", "voice", "switcher"])
    }

    func testUnknownPinnedRawNamesSurviveUnrelatedEditsAndProtectedWriteDoesNotBroadcast() async {
        let backend = InMemoryDefaultsBackend(values: [
            "flutter.shinphony.terminalPinnedActions.v1": .stringList(["switcher", "futurePinned99", "voice", "enter"]),
            "flutter.shinphony.terminalAccessoryActions.v1": .stringList(TerminalAccessoryAction.defaultActions.map(\.rawValue)),
        ])
        let store = DefaultsKeyBarSettingsStore(store: DefaultsStore(backend: backend))
        let model = KeyBarSettingsModel()
        await model.load(from: store)
        XCTAssertEqual(model.pinnedActions, [.switcher, .voice, .enter])
        XCTAssertTrue(model.snapshot.pinnedRawNames.contains("futurePinned99"))
        XCTAssertTrue(model.addAvailable(.f1))
        let ok = await model.save()
        XCTAssertTrue(ok)
        let reloaded = await store.loadKeyBarSettings()
        XCTAssertTrue(reloaded.pinnedRawNames.contains("futurePinned99"))

        // Corrupt (wrong type) pinned key is protected by DefaultsStore; trying to overwrite it must NOT broadcast.
        let corruptBackend = InMemoryDefaultsBackend(values: [
            "flutter.shinphony.terminalPinnedActions.v1": .int(42),
            "flutter.shinphony.terminalAccessoryActions.v1": .stringList(TerminalAccessoryAction.defaultActions.map(\.rawValue)),
        ])
        let corruptStore = DefaultsKeyBarSettingsStore(store: DefaultsStore(backend: corruptBackend))
        let protectedModel = KeyBarSettingsModel()
        await protectedModel.load(from: corruptStore)
        XCTAssertEqual(protectedModel.pinnedActions, [.switcher, .voice, .enter])
        var broadcasts = 0
        let observer = NotificationCenter.default.addObserver(
            forName: .keyBarSettingsChanged, object: protectedModel, queue: .main) { _ in
                MainActor.assumeIsolated { broadcasts += 1 }
            }
        defer { NotificationCenter.default.removeObserver(observer) }
        XCTAssertTrue(protectedModel.movePinned(from: 0, to: 2))
        let saved = await protectedModel.save()
        XCTAssertFalse(saved, "protected unreadable key refuses overwrite")
        XCTAssertEqual(broadcasts, 0, "failed save must never broadcast a bogus snapshot")
    }

    func testResetRestoresDefaultPinnedActionsAndAttachAfterAlt() async {
        let (model, store) = await loadedModel()
        XCTAssertTrue(model.moveBetweenPinnedAndActive(fromSection: .pinned, fromIndex: 0, toSection: .active, toIndex: 0))
        XCTAssertTrue(model.removePinned(at: 0))
        model.reset()
        XCTAssertEqual(model.pinnedActions, [.switcher, .voice, .enter])
        XCTAssertEqual(model.activeActions, TerminalAccessoryAction.defaultActions)
        let bar = KeyBarItem.bar(actions: model.activeActions, customActions: model.customActions)
        let altIndex = bar.firstIndex(of: .modifier(.alt))
        XCTAssertNotNil(altIndex)
        XCTAssertEqual(bar[altIndex! + 1], .action(.attach))
        await model.save()
        XCTAssertEqual(store.snapshot.pinnedRawNames, ["switcher", "voice", "enter"])
    }

    func testSpaceIsAvailableCanBeAddedPinnedPersistedAndDoesNotAlterDefaults() async throws {
        let space = try XCTUnwrap(TerminalAccessoryAction.byName("space"), "Issue #1039: TerminalAccessoryAction.space must exist")
        let (model, store) = await loadedModel()
        XCTAssertTrue(model.availableActions.contains(space))
        XCTAssertFalse(model.activeActions.contains(space))
        XCTAssertFalse(model.pinnedActions.contains(space))

        // Add Space from Available -> Active and persist across reload.
        XCTAssertTrue(model.addAvailable(space))
        XCTAssertFalse(model.availableActions.contains(space))
        XCTAssertTrue(model.activeActions.contains(space))
        await model.save()
        XCTAssertTrue(store.snapshot.activeRawNames.contains("space"))

        let reloadedActive = KeyBarSettingsModel()
        await reloadedActive.load(from: store)
        XCTAssertTrue(reloadedActive.activeActions.contains(space))
        XCTAssertFalse(reloadedActive.availableActions.contains(space))

        // Drag Space from Active -> Pinned Right (spills 4th item to Active front) and persist across reload.
        let spaceIndex = try XCTUnwrap(reloadedActive.activeActions.firstIndex(of: space))
        XCTAssertTrue(reloadedActive.moveBetweenPinnedAndActive(
            fromSection: .active, fromIndex: spaceIndex, toSection: .pinned, toIndex: 1))
        XCTAssertEqual(reloadedActive.pinnedActions, [.switcher, space, .voice])
        XCTAssertEqual(reloadedActive.activeActions.first, .enter)
        XCTAssertFalse(reloadedActive.activeActions.contains(space))
        await reloadedActive.save()
        XCTAssertEqual(store.snapshot.pinnedRawNames, ["switcher", "space", "voice"])

        let reloadedPinned = KeyBarSettingsModel()
        await reloadedPinned.load(from: store)
        XCTAssertEqual(reloadedPinned.pinnedActions, [.switcher, space, .voice])
        XCTAssertFalse(reloadedPinned.activeActions.contains(space))

        // Reset restores defaults without Space, returning Space to Available.
        reloadedPinned.reset()
        XCTAssertEqual(reloadedPinned.activeActions, TerminalAccessoryAction.defaultActions)
        XCTAssertEqual(reloadedPinned.pinnedActions, TerminalAccessoryAction.defaultPinnedActions)
        XCTAssertTrue(reloadedPinned.availableActions.contains(space))

        // Legacy migration stays unchanged.
        let migrated = KeyBarSettingsSnapshot.stored(
            rawNames: TerminalAccessoryAction.legacyDefaultActions.map(\.rawValue), customActions: [])
        XCTAssertEqual(migrated.activeActions, TerminalAccessoryAction.defaultActions)
        XCTAssertFalse(migrated.activeActions.contains(space))
    }
}

private extension Array {
    var single: Element { self[0] }
}
