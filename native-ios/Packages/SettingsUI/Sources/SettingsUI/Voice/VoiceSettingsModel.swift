import Foundation
import ShinL10n
import ShinModels

public struct VoiceSettingsError: Error, LocalizedError, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Where the settings page loads and stores the non-secret voice settings
/// (the app owns the UserDefaults/ShinStore side; NR-100 wires it).
@MainActor
public protocol VoiceSettingsStoring: AnyObject {
    func load() async -> VoiceSettings
    func save(_ settings: VoiceSettings) async throws
}

/// Where API keys live. Only trimmed strings go here; nothing in this store is
/// ever encoded into the public settings JSON. The app wires the Keychain.
@MainActor
public protocol VoiceSecretStoring: AnyObject {
    func read() async -> [String: String]
    func write(_ keys: [String: String]) async throws
}

/// One editable text field of the voice settings page.
public enum VoiceSettingsField: String, CaseIterable, Sendable {
    case openAiBase
    case openAiModel
    case openAiKey
    case bailianModel
    case bailianKey
    case sonioxModel
    case sonioxKey
    case postBase
    case postModel
    case postKey

    public var isSecret: Bool {
        switch self {
        case .openAiKey, .bailianKey, .sonioxKey, .postKey: return true
        default: return false
        }
    }

    public var isURL: Bool {
        switch self {
        case .openAiBase, .postBase: return true
        default: return false
        }
    }

    public var label: String {
        switch self {
        case .openAiBase, .postBase: return L10n.Settings.Voice.baseURL
        case .openAiModel, .bailianModel, .sonioxModel, .postModel: return L10n.Settings.Voice.model
        default: return L10n.Settings.Voice.apiKey
        }
    }
}

/// App-owned state behind Settings › Voice input (NR-53b). The page reads and
/// edits this; all voice engines and AI post-processing are available to every user.
@MainActor
public final class VoiceSettingsModel {
    public private(set) var settings: VoiceSettings
    /// The secret values last read or written; never persisted with `settings`.
    public private(set) var keys: [String: String] = [:]
    public private(set) var dirty = false
    public private(set) var saveError: String?
    public let advanced: Bool

    private let settingsStore: any VoiceSettingsStoring
    private let secretStore: any VoiceSecretStoring

    public init(
        settingsStore: any VoiceSettingsStoring,
        secretStore: any VoiceSecretStoring,
        allowAdvanced: @escaping @MainActor () -> Bool = { true }
    ) {
        self.settingsStore = settingsStore
        self.secretStore = secretStore
        settings = VoiceSettings()
        advanced = allowAdvanced()
    }

    /// Loads the stored settings and overlays the keys from the secret store.
    public func load() async {
        var loaded = await settingsStore.load()
        let secrets = await secretStore.read()
        // The secret store wins; an absent entry keeps whatever the settings
        // store supplied (it normally carries none, since keys are never written there).
        func overlay(_ slot: String, _ current: String) -> String {
            guard let value = secrets[slot], !value.isEmpty else { return current }
            return value
        }
        loaded = loaded.copyWith(
            openAiKey: overlay("openAi", loaded.openAiKey),
            bailianKey: overlay("bailian", loaded.bailianKey),
            sonioxKey: overlay("soniox", loaded.sonioxKey),
            postKey: overlay("post", loaded.postKey))
        settings = loaded
        keys = settings.secretKeys
        dirty = false
        saveError = nil
    }

    public func setEngine(_ engine: VoiceEngine) {
        apply { $0.engine = engine }
    }

    public func setLanguage(_ language: String) {
        guard VoiceSettings.voiceLanguages[language] != nil else { return }
        apply { $0.language = language }
    }

    public func setPostEnabled(_ enabled: Bool) {
        apply { $0.postEnabled = enabled }
    }

    public func setDefaultStyle(_ id: String) {
        apply { $0.defaultStyleId = id }
    }

    public func setSkipPreview(_ skip: Bool) {
        apply { $0.skipPreview = skip }
    }

    public func setField(_ field: VoiceSettingsField, _ value: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        apply {
            switch field {
            case .openAiBase: $0.openAiBaseUrl = trimmed
            case .openAiModel: $0.openAiModel = trimmed
            case .openAiKey: $0.openAiKey = trimmed
            case .bailianModel: $0.bailianModel = trimmed
            case .bailianKey: $0.bailianKey = trimmed
            case .sonioxModel: $0.sonioxModel = trimmed
            case .sonioxKey: $0.sonioxKey = trimmed
            case .postBase: $0.postBaseUrl = trimmed
            case .postModel: $0.postModel = trimmed
            case .postKey: $0.postKey = trimmed
            }
        }
    }

    public func fieldValue(_ field: VoiceSettingsField) -> String {
        switch field {
        case .openAiBase: return settings.openAiBaseUrl
        case .openAiModel: return settings.openAiModel
        case .openAiKey: return settings.openAiKey
        case .bailianModel: return settings.bailianModel
        case .bailianKey: return settings.bailianKey
        case .sonioxModel: return settings.sonioxModel
        case .sonioxKey: return settings.sonioxKey
        case .postBase: return settings.postBaseUrl
        case .postModel: return settings.postModel
        case .postKey: return settings.postKey
        }
    }

    /// The fields the chosen engine (and post-processing) needs.
    public var visibleFields: [VoiceSettingsField] {
        var fields: [VoiceSettingsField] = []
        switch settings.engine {
        case .apple:
            break
        case .openAiCompatible:
            fields += [.openAiBase, .openAiModel, .openAiKey]
        case .bailian:
            fields += [.bailianModel, .bailianKey]
        case .soniox:
            fields += [.sonioxModel, .sonioxKey]
        }
        if settings.postEnabled {
            fields += [.postBase, .postModel, .postKey]
        }
        return fields
    }

    @discardableResult
    public func addCustomStyle(name: String, prompt: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !prompt.isEmpty, settings.customStyles.count < 12 else { return false }
        let style = VoiceStyle(
            id: "custom-\(Int(Date().timeIntervalSince1970 * 1_000_000))",
            name: name, prompt: prompt)
        apply { $0.customStyles.append(style) }
        return true
    }

    @discardableResult
    public func updateCustomStyle(id: String, name: String, prompt: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !prompt.isEmpty,
              let index = settings.customStyles.firstIndex(where: { $0.id == id }) else { return false }
        apply {
            $0.customStyles[index].name = name
            $0.customStyles[index].prompt = prompt
        }
        return true
    }

    public func deleteCustomStyle(id: String) {
        apply { $0.customStyles.removeAll { $0.id == id } }
        if settings.defaultStyleId == id { apply { $0.defaultStyleId = VoiceSettings.builtInStyles[0].id } }
    }

    /// Writes the keys to the secret store and the rest to the settings store.
    /// A failure keeps everything in memory so the page can retry and show why.
    @discardableResult
    public func save() async -> Bool {
        guard dirty else { return true }
        keys = settings.secretKeys
        do {
            try await secretStore.write(keys)
            try await settingsStore.save(settingsWithoutSecrets)
        } catch {
            saveError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
        dirty = false
        saveError = nil
        return true
    }

    /// The settings exactly as they may be persisted publicly: no keys.
    public var settingsWithoutSecrets: VoiceSettings {
        settings.copyWith(openAiKey: "", bailianKey: "", sonioxKey: "", postKey: "")
    }

    private func apply(_ change: (inout VoiceSettings) -> Void) {
        change(&settings)
        keys = settings.secretKeys
        dirty = true
        saveError = nil
    }
}
