import Foundation
import ShinL10n
import ShinStore
import XCTest
@testable import SettingsUI

private actor MemoryLanguageStore: LanguagePersisting {
    private(set) var saved: [AppLanguageSelection] = []
    private let initial: AppLanguageSelection

    init(initial: AppLanguageSelection = .explicit(.english)) { self.initial = initial }
    init(initial: AppLanguage) { self.initial = .explicit(initial) }

    func loadSelection() async -> AppLanguageSelection { initial }
    func saveSelection(_ selection: AppLanguageSelection) async { saved.append(selection) }
}

@MainActor
private final class RecordingLanguageApplier: LanguageApplying {
    var calls: [AppLanguage] = []
    func applyLanguage(_ language: AppLanguage) { calls.append(language) }
}

private final class PostCounter: @unchecked Sendable {
    var count = 0
}

/// #906 PR 1 (criterion 1.3): one change → one apply, one notification, one write; the same choice again → none.
@MainActor
final class LanguageSettingsModelTests: XCTestCase {
    override func tearDown() async throws {
        ShinL10n.setLanguage(.english, notify: false)
        try await super.tearDown()
    }

    func testSelectNotifiesOncePersistsAndIgnoresDuplicateSelection() async {
        ShinL10n.setLanguage(.english, notify: false)
        let store = MemoryLanguageStore()
        let applier = RecordingLanguageApplier()
        let model = LanguageSettingsModel(store: store, applier: applier)
        XCTAssertEqual(model.current, .english)

        let posts = PostCounter()
        let token = NotificationCenter.default.addObserver(forName: .shinLanguageDidChange, object: nil, queue: nil) { _ in
            posts.count += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        XCTAssertTrue(model.select(.simplifiedChinese))
        XCTAssertEqual(applier.calls, [.simplifiedChinese])
        XCTAssertEqual(posts.count, 1)
        XCTAssertEqual(ShinL10n.currentLanguage, .simplifiedChinese)
        await model.flush()
        let saved = await store.saved
        XCTAssertEqual(saved, [.explicit(.simplifiedChinese)])

        XCTAssertFalse(model.select(.simplifiedChinese))
        await model.flush()
        XCTAssertEqual(applier.calls, [.simplifiedChinese])
        XCTAssertEqual(posts.count, 1)
        let savedAgain = await store.saved
        XCTAssertEqual(savedAgain, [.explicit(.simplifiedChinese)])
    }

    func testLoadAdoptsTheStoredLanguageWithoutNotifying() async {
        ShinL10n.setLanguage(.english, notify: false)
        let applier = RecordingLanguageApplier()
        let model = LanguageSettingsModel(store: MemoryLanguageStore(initial: .traditionalChinese), applier: applier)
        await model.load()
        XCTAssertEqual(model.current, .traditionalChinese)
        XCTAssertEqual(applier.calls, [])
    }

    /// #906 PR 2 carry-over B: a `-ShinAppLanguage` launch keeps the language the bootstrap switched to.
    func testLoadKeepsTheLaunchArgumentLanguageOverTheStoredOne() async {
        ShinL10n.setLanguage(.simplifiedChinese, notify: false)
        defer { ShinL10n.setLanguage(.english, notify: false) }
        let model = LanguageSettingsModel(
            store: MemoryLanguageStore(initial: .traditionalChinese),
            launchArguments: ["Shinphony", AppLanguageBootstrap.launchArgument, "zh-Hans"])
        await model.load()
        XCTAssertEqual(model.current, .simplifiedChinese)
        XCTAssertEqual(ShinL10n.currentLanguage, .simplifiedChinese)
    }

    func testDefaultsStoreWritesTheFlutterKeyAndMirrorsThePerAppLanguage() async {
        let backend = InMemoryDefaultsBackend()
        let preferences = InMemoryAppLanguagePreferences(globalAppleLanguages: ["zh-Hans-CN"])
        let store = DefaultsAppLanguageStore(store: DefaultsStore(backend: backend), preferences: preferences)
        let initial = await store.loadSelection()
        XCTAssertEqual(initial, .system)
        await store.saveSelection(.explicit(.traditionalChinese))
        let snapshot = await backend.snapshot()
        XCTAssertEqual(snapshot["flutter.shinphony.appLanguage.v1"], .string("zh-Hant"))
        XCTAssertEqual(preferences.perAppAppleLanguages, ["zh-Hant"])
        XCTAssertEqual(preferences.syncedAppleLanguage, "zh-Hant")
        let loaded = await store.loadSelection()
        XCTAssertEqual(loaded, .explicit(.traditionalChinese))

        await store.saveSelection(.system)
        let reset = await backend.snapshot()
        XCTAssertEqual(reset["flutter.shinphony.appLanguage.v1"], .string("system"))
        XCTAssertNil(preferences.perAppAppleLanguages)
        XCTAssertNil(preferences.syncedAppleLanguage)
        let loadedSystem = await store.loadSelection()
        XCTAssertEqual(loadedSystem, .system)
    }

    /// #952 PR 1 (criterion 1c): Follow System is the default, resolves through the injected detector, and
    /// switching between it and an explicit language applies live only when the shown language changes.
    func testFollowSystemDefaultAndSwitching() async {
        ShinL10n.setLanguage(.english, notify: false)
        let store = MemoryLanguageStore(initial: .system)
        let applier = RecordingLanguageApplier()
        let model = LanguageSettingsModel(store: store, applier: applier, launchArguments: [],
                                          systemLanguage: { .simplifiedChinese })
        await model.load()
        XCTAssertEqual(model.selection, .system)
        XCTAssertEqual(model.current, .simplifiedChinese)
        XCTAssertEqual(model.systemLanguage, .simplifiedChinese)
        XCTAssertEqual(applier.calls, [])
        XCTAssertEqual(model.options, [.system, .explicit(.english), .explicit(.simplifiedChinese),
                                       .explicit(.traditionalChinese), .explicit(.japanese), .explicit(.korean),
                                       .explicit(.german), .explicit(.french), .explicit(.spanish)])

        XCTAssertTrue(model.select(.explicit(.traditionalChinese)))
        XCTAssertEqual(model.selection, .explicit(.traditionalChinese))
        XCTAssertEqual(ShinL10n.currentLanguage, .traditionalChinese)
        XCTAssertEqual(applier.calls, [.traditionalChinese])

        XCTAssertTrue(model.select(.system))
        XCTAssertEqual(model.selection, .system)
        XCTAssertEqual(model.current, .simplifiedChinese)
        XCTAssertEqual(ShinL10n.currentLanguage, .simplifiedChinese)
        XCTAssertEqual(applier.calls, [.traditionalChinese, .simplifiedChinese])
        XCTAssertFalse(model.select(.system))

        // Same language, different selection: saved, no relabel.
        XCTAssertTrue(model.select(.explicit(.simplifiedChinese)))
        XCTAssertEqual(applier.calls, [.traditionalChinese, .simplifiedChinese])
        await model.flush()
        let saved = await store.saved
        XCTAssertEqual(saved, [.explicit(.traditionalChinese), .system, .explicit(.simplifiedChinese)])

        let fresh = LanguageSettingsModel(store: MemoryLanguageStore(initial: .system), launchArguments: [],
                                          systemLanguage: { .english })
        XCTAssertEqual(fresh.selection, .system)
    }
}
