import Foundation
import ShinModels
import XCTest
@testable import SettingsUI

@MainActor
final class FakeVoiceSettingsStore: VoiceSettingsStoring {
    var stored = VoiceSettings()
    private(set) var saves = 0
    private(set) var lastSaved: VoiceSettings?
    var saveError: Error?

    func load() async -> VoiceSettings { stored }

    func save(_ settings: VoiceSettings) async throws {
        saves += 1
        lastSaved = settings
        if let saveError { throw saveError }
        var kept = settings
        kept.openAiKey = ""
        kept.bailianKey = ""
        kept.sonioxKey = ""
        kept.postKey = ""
        stored = kept
    }
}

@MainActor
final class FakeVoiceSecretStore: VoiceSecretStoring {
    var keys: [String: String] = [:]
    private(set) var writes = 0
    var writeError: Error?

    func read() async -> [String: String] { keys }

    func write(_ keys: [String: String]) async throws {
        writes += 1
        if let writeError { throw writeError }
        self.keys = keys.filter { !$0.value.isEmpty }
    }
}

/// NR-53b: the settings model. All cloud engines and AI post-processing are free;
/// keys live only in the injected secret store and never in the settings JSON.
@MainActor
final class VoiceSettingsModelTests: XCTestCase {
    private func makeModel(
        settings: VoiceSettings = VoiceSettings(),
        keys: [String: String] = [:],
        advanced: Bool = true
    ) async -> (VoiceSettingsModel, FakeVoiceSettingsStore, FakeVoiceSecretStore) {
        let store = FakeVoiceSettingsStore()
        store.stored = settings
        let secrets = FakeVoiceSecretStore()
        secrets.keys = keys
        let model = VoiceSettingsModel(
            settingsStore: store, secretStore: secrets, allowAdvanced: { advanced })
        await model.load()
        return (model, store, secrets)
    }

    func testCloudEnginesAndPostProcessingAreEnabledByDefault() async {
        let store = FakeVoiceSettingsStore()
        let secrets = FakeVoiceSecretStore()
        let model = VoiceSettingsModel(settingsStore: store, secretStore: secrets)
        await model.load()
        XCTAssertTrue(model.advanced)
    }

    func testEngineAndPostProcessChoicesArePersistedWithoutKeys() async throws {
        let (model, store, secrets) = await makeModel(keys: ["openAi": "secret-openai"], advanced: true)
        XCTAssertEqual(model.settings.openAiKey, "secret-openai", "keys are read from the secret store")
        model.setEngine(.openAiCompatible)
        model.setField(.openAiBase, "https://example.invalid/v1")
        model.setField(.openAiModel, "whisper-1")
        model.setPostEnabled(true)
        model.setDefaultStyle("polish")
        XCTAssertTrue(model.dirty)
        let didSave = await model.save()
        XCTAssertTrue(didSave)

        let saved = try XCTUnwrap(store.lastSaved)
        XCTAssertEqual(saved.engine, .openAiCompatible)
        XCTAssertEqual(saved.openAiBaseUrl, "https://example.invalid/v1")
        XCTAssertEqual(saved.postEnabled, true)
        XCTAssertEqual(saved.defaultStyleId, "polish")
        XCTAssertEqual(saved.openAiKey, "")
        XCTAssertEqual(saved.postKey, "")
        let json = String(decoding: try JSONEncoder().encode(saved), as: UTF8.self)
        XCTAssertFalse(json.contains("secret-openai"))
        XCTAssertFalse(json.contains("\"openAiKey\""))
        XCTAssertEqual(secrets.keys["openAi"], "secret-openai", "keys stay in the secret store")
        XCTAssertEqual(store.saves, 1)
        XCTAssertFalse(model.dirty)
    }

    func testEditingASecretKeyWritesItOnlyToTheSecretStore() async throws {
        let (model, store, secrets) = await makeModel(advanced: true)
        model.setField(.bailianKey, "bailian-secret")
        let didSave = await model.save()
        XCTAssertTrue(didSave)
        XCTAssertEqual(secrets.keys["bailian"], "bailian-secret")
        XCTAssertEqual(store.lastSaved?.bailianKey, "")
        let json = String(decoding: try JSONEncoder().encode(try XCTUnwrap(store.lastSaved)), as: UTF8.self)
        XCTAssertFalse(json.contains("bailian-secret"))
    }

    func testSavingReportsAFailureAndKeepsTheDraft() async {
        let (model, store, _) = await makeModel(advanced: true)
        store.saveError = VoiceSettingsError("The store is read-only.")
        model.setSkipPreview(true)
        let didSave = await model.save()
        XCTAssertFalse(didSave)
        XCTAssertEqual(model.saveError, "The store is read-only.")
        XCTAssertTrue(model.dirty, "the edit is kept for a retry")
        XCTAssertEqual(model.settings.skipPreview, true)
    }

    func testLanguageAndSkipPreviewAreEditable() async {
        let (model, _, _) = await makeModel(advanced: true)
        model.setLanguage("zh-CN")
        model.setSkipPreview(true)
        XCTAssertEqual(model.settings.language, "zh-CN")
        XCTAssertEqual(model.settings.skipPreview, true)
        XCTAssertEqual(model.settings.defaultStyle, VoiceSettings.builtInStyles[0])
    }

    func testCustomStylesAreValidatedAndCappedAtTwelve() async {
        let (model, _, _) = await makeModel(advanced: true)
        XCTAssertFalse(model.addCustomStyle(name: "", prompt: "x"), "a name is required")
        XCTAssertFalse(model.addCustomStyle(name: "Mine", prompt: "  "), "an instruction is required")
        XCTAssertTrue(model.addCustomStyle(name: "Mine", prompt: "Translate into German."))
        XCTAssertEqual(model.settings.customStyles.count, 1)
        let id = model.settings.customStyles[0].id
        XCTAssertTrue(model.updateCustomStyle(id: id, name: "Mine 2", prompt: "Translate into French."))
        XCTAssertEqual(model.settings.customStyles[0].name, "Mine 2")
        for index in model.settings.customStyles.count ..< 12 {
            XCTAssertTrue(model.addCustomStyle(name: "Style \(index)", prompt: "Do \(index)."))
        }
        XCTAssertFalse(model.addCustomStyle(name: "Too many", prompt: "No."))
        model.deleteCustomStyle(id: id)
        XCTAssertEqual(model.settings.customStyles.count, 11)
    }
}
