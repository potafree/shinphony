import Foundation
import ShinL10n

public enum VoiceEngine: String, Equatable, Sendable, Codable, CaseIterable {
    case apple
    case openAiCompatible
    case bailian
    case soniox

    public var label: String {
        switch self {
        case .apple: return "Apple"
        case .openAiCompatible: return L10n.Models.voiceEngineOpenAiCompatible
        case .bailian: return L10n.Models.voiceEngineBailian
        case .soniox: return "Soniox"
        }
    }

    public var needsKey: Bool {
        return self != .apple
    }

    public static func byName(_ name: String?) -> VoiceEngine? {
        guard let name else { return nil }
        return VoiceEngine(rawValue: name)
    }
}

public struct VoiceStyle: Equatable, Sendable, Codable {
    public var id: String
    public var name: String
    public var prompt: String

    public init(id: String, name: String, prompt: String) {
        self.id = id
        self.name = name
        self.prompt = prompt
    }

    /// The name to show: built-in styles follow the UI language (#906); `name` stays the stored English name.
    public var displayName: String {
        switch id {
        case "raw": L10n.Models.voiceStyleRaw
        case "polish": L10n.Models.voiceStylePolish
        case "agent": L10n.Models.voiceStyleAgent
        case "english": L10n.Models.voiceStyleEnglish
        default: name
        }
    }

    public var isRaw: Bool {
        return prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

public struct VoiceSettings: Equatable, Sendable {
    public var engine: VoiceEngine
    public var language: String
    public var openAiBaseUrl: String
    public var openAiModel: String
    public var openAiKey: String
    public var bailianBaseUrl: String
    public var bailianModel: String
    public var bailianKey: String
    public var sonioxModel: String
    public var sonioxKey: String
    public var postEnabled: Bool
    public var postBaseUrl: String
    public var postModel: String
    public var postKey: String
    public var defaultStyleId: String
    public var customStyles: [VoiceStyle]
    public var skipPreview: Bool

    public static let defaultOpenAiBaseUrl = "https://api.openai.com/v1"
    public static let defaultOpenAiModel = "gpt-4o-mini-transcribe"
    public static let bailianDefaultBase = "https://dashscope.aliyuncs.com/compatible-mode/v1"
    public static let bailianDefaultAsrModel = "qwen3-asr-flash"
    public static let sonioxDefaultModel = "stt-rt-v4"
    public static let defaultPostBaseUrl = "https://api.openai.com/v1"
    public static let defaultPostModel = "gpt-4.1-mini"

    public static let builtInStyles: [VoiceStyle] = [
        VoiceStyle(id: "raw", name: "Original", prompt: ""),
        VoiceStyle(id: "polish", name: "Polish", prompt: "Clean up this dictated text: fix recognition errors and punctuation, and remove filler words (for example 嗯, 啊, 那个, um, uh, like) and false starts. Otherwise keep the speaker's wording. Keep the language, meaning and technical terms (commands, file names, code identifiers) unchanged."),
        VoiceStyle(id: "agent", name: "Agent prompt", prompt: "Rewrite this dictated text as a clear, concise instruction for an AI coding agent. Keep every requirement and technical term; do not add new requirements. Keep the original language."),
        VoiceStyle(id: "english", name: "To English", prompt: "Translate this dictated text into natural English. Preserve the meaning and technical terms, keep it concise."),
    ]

    /// Dictation languages by code; names are endonyms, except Automatic, which follows the UI language (#906).
    public static var voiceLanguages: [String: String] { [
        "auto": L10n.Models.voiceLanguageAuto,
        "zh-CN": "中文（普通话）",
        "en-US": "English (US)",
        "ja-JP": "日本語",
        "zh-TW": "中文（台灣）",
        "zh-HK": "粵語",
        "ko-KR": "한국어",
        "fr-FR": "Français",
        "de-DE": "Deutsch",
        "es-ES": "Español",
    ] }

    public init(
        engine: VoiceEngine = .apple,
        language: String = "auto",
        openAiBaseUrl: String = VoiceSettings.defaultOpenAiBaseUrl,
        openAiModel: String = VoiceSettings.defaultOpenAiModel,
        openAiKey: String = "",
        bailianBaseUrl: String = VoiceSettings.bailianDefaultBase,
        bailianModel: String = VoiceSettings.bailianDefaultAsrModel,
        bailianKey: String = "",
        sonioxModel: String = VoiceSettings.sonioxDefaultModel,
        sonioxKey: String = "",
        postEnabled: Bool = false,
        postBaseUrl: String = VoiceSettings.defaultPostBaseUrl,
        postModel: String = VoiceSettings.defaultPostModel,
        postKey: String = "",
        defaultStyleId: String = "raw",
        customStyles: [VoiceStyle] = [],
        skipPreview: Bool = false
    ) {
        self.engine = engine
        self.language = language
        self.openAiBaseUrl = openAiBaseUrl
        self.openAiModel = openAiModel
        self.openAiKey = openAiKey
        self.bailianBaseUrl = bailianBaseUrl
        self.bailianModel = bailianModel
        self.bailianKey = bailianKey
        self.sonioxModel = sonioxModel
        self.sonioxKey = sonioxKey
        self.postEnabled = postEnabled
        self.postBaseUrl = postBaseUrl
        self.postModel = postModel
        self.postKey = postKey
        self.defaultStyleId = defaultStyleId
        self.customStyles = customStyles
        self.skipPreview = skipPreview
    }

    public var styles: [VoiceStyle] {
        return Self.builtInStyles + customStyles
    }

    public var availableStyles: [VoiceStyle] {
        return postConfigured ? styles : [Self.builtInStyles[0]]
    }

    public var defaultStyle: VoiceStyle {
        return availableStyles.first(where: { $0.id == defaultStyleId }) ?? Self.builtInStyles[0]
    }

    public var postConfigured: Bool {
        return postEnabled
            && !postBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !postModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !postKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var engineConfigured: Bool {
        switch engine {
        case .apple:
            return true
        case .openAiCompatible:
            return !openAiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !openAiBaseUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !openAiModel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .bailian:
            return !bailianKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .soniox:
            return !sonioxKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public var secretKeys: [String: String] {
        return [
            "openAi": openAiKey.trimmingCharacters(in: .whitespacesAndNewlines),
            "bailian": bailianKey.trimmingCharacters(in: .whitespacesAndNewlines),
            "soniox": sonioxKey.trimmingCharacters(in: .whitespacesAndNewlines),
            "post": postKey.trimmingCharacters(in: .whitespacesAndNewlines),
        ]
    }

    public func copyWith(
        engine: VoiceEngine? = nil,
        language: String? = nil,
        openAiBaseUrl: String? = nil,
        openAiModel: String? = nil,
        openAiKey: String? = nil,
        bailianBaseUrl: String? = nil,
        bailianModel: String? = nil,
        bailianKey: String? = nil,
        sonioxModel: String? = nil,
        sonioxKey: String? = nil,
        postEnabled: Bool? = nil,
        postBaseUrl: String? = nil,
        postModel: String? = nil,
        postKey: String? = nil,
        defaultStyleId: String? = nil,
        customStyles: [VoiceStyle]? = nil,
        skipPreview: Bool? = nil
    ) -> VoiceSettings {
        return VoiceSettings(
            engine: engine ?? self.engine,
            language: language ?? self.language,
            openAiBaseUrl: openAiBaseUrl ?? self.openAiBaseUrl,
            openAiModel: openAiModel ?? self.openAiModel,
            openAiKey: openAiKey ?? self.openAiKey,
            bailianBaseUrl: bailianBaseUrl ?? self.bailianBaseUrl,
            bailianModel: bailianModel ?? self.bailianModel,
            bailianKey: bailianKey ?? self.bailianKey,
            sonioxModel: sonioxModel ?? self.sonioxModel,
            sonioxKey: sonioxKey ?? self.sonioxKey,
            postEnabled: postEnabled ?? self.postEnabled,
            postBaseUrl: postBaseUrl ?? self.postBaseUrl,
            postModel: postModel ?? self.postModel,
            postKey: postKey ?? self.postKey,
            defaultStyleId: defaultStyleId ?? self.defaultStyleId,
            customStyles: customStyles ?? self.customStyles,
            skipPreview: skipPreview ?? self.skipPreview
        )
    }

    public func withSecretKeys(_ keys: [String: String]) -> VoiceSettings {
        return copyWith(
            openAiKey: keys["openAi"] ?? "",
            bailianKey: keys["bailian"] ?? "",
            sonioxKey: keys["soniox"] ?? "",
            postKey: keys["post"] ?? ""
        )
    }
}

extension VoiceSettings: Codable {
    private enum CodingKeys: String, CodingKey {
        case v
        case engine
        case language
        case openAiBaseUrl
        case openAiModel
        case bailianBaseUrl
        case bailianModel
        case sonioxModel
        case postEnabled
        case postBaseUrl
        case postModel
        case defaultStyleId
        case customStyles
        case skipPreview
    }

    public init(from decoder: Decoder) throws {
        let defaults = VoiceSettings()
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func stringValue(_ key: CodingKeys, fallback: String) -> String {
            let raw = (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil
            guard let raw else { return fallback }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? fallback : trimmed
        }
        let engineName = (try? container.decodeIfPresent(String.self, forKey: .engine)) ?? nil
        let languageName = (try? container.decodeIfPresent(String.self, forKey: .language)) ?? nil
        var styles: [VoiceStyle] = []
        if let rawStyles = ((try? container.decodeIfPresent([VoiceSettingsJSONValue].self, forKey: .customStyles)) ?? nil) {
            for raw in rawStyles.prefix(12) {
                if let style = VoiceSettingsJSONValue.voiceStyle(raw) {
                    styles.append(style)
                }
            }
        }
        self.init(
            engine: VoiceEngine.byName(engineName) ?? defaults.engine,
            language: languageName.flatMap { VoiceSettings.voiceLanguages[$0] != nil ? $0 : nil } ?? defaults.language,
            openAiBaseUrl: stringValue(.openAiBaseUrl, fallback: defaults.openAiBaseUrl),
            openAiModel: stringValue(.openAiModel, fallback: defaults.openAiModel),
            bailianBaseUrl: stringValue(.bailianBaseUrl, fallback: defaults.bailianBaseUrl),
            bailianModel: stringValue(.bailianModel, fallback: defaults.bailianModel),
            sonioxModel: stringValue(.sonioxModel, fallback: defaults.sonioxModel),
            postEnabled: ((try? container.decodeIfPresent(Bool.self, forKey: .postEnabled)) ?? nil) == true,
            postBaseUrl: stringValue(.postBaseUrl, fallback: defaults.postBaseUrl),
            postModel: stringValue(.postModel, fallback: defaults.postModel),
            defaultStyleId: stringValue(.defaultStyleId, fallback: defaults.defaultStyleId),
            customStyles: styles,
            skipPreview: ((try? container.decodeIfPresent(Bool.self, forKey: .skipPreview)) ?? nil) == true
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(1, forKey: .v)
        try container.encode(engine.rawValue, forKey: .engine)
        try container.encode(language, forKey: .language)
        try container.encode(openAiBaseUrl, forKey: .openAiBaseUrl)
        try container.encode(openAiModel, forKey: .openAiModel)
        try container.encode(bailianBaseUrl, forKey: .bailianBaseUrl)
        try container.encode(bailianModel, forKey: .bailianModel)
        try container.encode(sonioxModel, forKey: .sonioxModel)
        try container.encode(postEnabled, forKey: .postEnabled)
        try container.encode(postBaseUrl, forKey: .postBaseUrl)
        try container.encode(postModel, forKey: .postModel)
        try container.encode(defaultStyleId, forKey: .defaultStyleId)
        try container.encode(customStyles, forKey: .customStyles)
        try container.encode(skipPreview, forKey: .skipPreview)
    }
}

private enum VoiceSettingsJSONValue: Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([VoiceSettingsJSONValue])
    case object([String: VoiceSettingsJSONValue])

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([VoiceSettingsJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: VoiceSettingsJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "unsupported JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case let .bool(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .string(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        }
    }

    var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    static func voiceStyle(_ raw: VoiceSettingsJSONValue) -> VoiceStyle? {
        guard case let .object(fields) = raw,
              let id = fields["id"]?.stringValue,
              let name = fields["name"]?.stringValue,
              let prompt = fields["prompt"]?.stringValue,
              !id.isEmpty,
              !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return VoiceStyle(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines), prompt: prompt)
    }
}
