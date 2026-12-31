import Foundation
import SettingsUI
import ShinModels
import ShinStore
import ShinVoice

/// Settings › Voice input (U19): the public settings JSON, never secret keys.
@MainActor public final class DefaultsVoiceSettingsStore: VoiceSettingsStoring {
    private let defaults: DefaultsStore
    private let receipt: MigrationReceipt

    public init(defaults: DefaultsStore, receipt: MigrationReceipt) {
        self.defaults = defaults
        self.receipt = receipt
    }

    public func load() async -> VoiceSettings {
        await defaults.read(DefaultsKeys.voiceSettings).value ?? VoiceSettings()
    }

    public func save(_ settings: VoiceSettings) async throws {
        try await defaults.write(settings.withoutSecrets, to: DefaultsKeys.voiceSettings, receipt: receipt)
    }
}

extension VoiceSettings {
    var withoutSecrets: VoiceSettings {
        copyWith(openAiKey: "", bailianKey: "", sonioxKey: "", postKey: "")
    }
}

/// K7 voice API keys, one keychain item per provider. Nothing here is ever written into U19.
@MainActor public final class KeychainVoiceSecretStore: VoiceSecretStoring {
    public static let providers = ["openAi", "bailian", "soniox", "post"]
    private let keychain: KeychainStore

    public init(keychain: KeychainStore) {
        self.keychain = keychain
    }

    public func read() async -> [String: String] {
        var keys: [String: String] = [:]
        for provider in Self.providers {
            guard case let .ok(value)? = try? await keychain.read(KeychainKeys.voiceKey(provider: provider)),
                  !value.isEmpty else { continue }
            keys[provider] = value
        }
        return keys
    }

    public func write(_ keys: [String: String]) async throws {
        for provider in Self.providers {
            let key = KeychainKeys.voiceKey(provider: provider)
            let value = (keys[provider] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty {
                if case .ok = try await keychain.read(key) {
                    try await keychain.deleteOnUserRequest(key)
                }
            } else {
                try await keychain.write(value, to: key)
            }
        }
    }
}

private final class M5MainActorBool: @unchecked Sendable {
    private let value: @MainActor () -> Bool

    init(_ value: @escaping @MainActor () -> Bool) {
        self.value = value
    }

    func callAsFunction() -> Bool {
        MainActor.assumeIsolated { value() }
    }
}

/// NR-100: the voice settings and dictation wiring shared by the terminal page and Settings › Voice input.
@MainActor public enum M5VoiceWiring {
    public static func loadSettings(defaults: DefaultsStore, keychain: KeychainStore) async -> VoiceSettings {
        let store = DefaultsVoiceSettingsStore(defaults: defaults, receipt: await defaults.migrationRead().receipt)
        let secrets = KeychainVoiceSecretStore(keychain: keychain)
        var settings = await store.load()
        let keys = await secrets.read()
        settings = settings.withSecretKeys(keys)
        return settings
    }

    public static func settingsModel(
        defaults: DefaultsStore, keychain: KeychainStore
    ) async -> VoiceSettingsModel {
        let model = VoiceSettingsModel(
            settingsStore: DefaultsVoiceSettingsStore(defaults: defaults, receipt: await defaults.migrationRead().receipt),
            secretStore: KeychainVoiceSecretStore(keychain: keychain),
            allowAdvanced: { true })
        await model.load()
        return model
    }

    public static func inputController(
        recorder: any VoiceRecorder = AppleSpeechRecorder(),
        service: any VoiceCloudServing = VoiceCloudClient(),
        defaults: DefaultsStore,
        keychain: KeychainStore,
        allowAdvanced: @escaping @MainActor () -> Bool
    ) -> VoiceInputController {
        let allowed = M5MainActorBool(allowAdvanced)
        return VoiceInputController(
            recorder: recorder, service: service,
            loadSettings: { await M5VoiceWiring.loadSettings(defaults: defaults, keychain: keychain) },
            allowAdvanced: { allowed() })
    }
}
