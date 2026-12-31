import Foundation

extension L10n.Settings {
    /// Voice input settings page (#906 PR 2).
    public enum Voice {
        public static var language: String { ShinL10n.tr("settings.voice.language", fallback: "Language") }
        public static var title: String { ShinL10n.tr("settings.voice.title", fallback: "Voice input") }
        public static func couldNotSave(_ error: String) -> String {
            ShinL10n.trFormat("settings.voice.couldNotSave", fallback: "Could not save: %@", error)
        }
        public static var intro: String {
            ShinL10n.tr("settings.voice.intro", fallback: "Hold the microphone in the terminal key bar to talk, or tap it for hands-free. You can review and edit the text before it is inserted. Nothing is sent to the terminal until you choose Insert.")
        }
        public static var speechEngine: String { ShinL10n.tr("settings.voice.engine", fallback: "Speech engine") }
        public static var postProcessing: String { ShinL10n.tr("settings.voice.post", fallback: "Post-processing") }
        public static var postEndpoint: String {
            ShinL10n.tr("settings.voice.postEndpoint", fallback: "Any OpenAI-compatible /chat/completions endpoint, for example OpenAI, Alibaba Model Studio, Groq or DeepSeek. Text goes directly to that provider.")
        }
        public static var defaultStyle: String { ShinL10n.tr("settings.voice.defaultStyle", fallback: "Default style") }
        public static var styleCaption: String {
            ShinL10n.tr("settings.voice.styleCaption", fallback: "Applied after each recording. In the preview you can switch styles; the original is always kept.")
        }
        public static var insertCaption: String {
            ShinL10n.tr("settings.voice.insertCaption", fallback: "Text is inserted at the cursor. Enter is never pressed automatically.")
        }
        public static var privacy: String { ShinL10n.tr("settings.voice.privacy", fallback: "Privacy") }
        public static var privacyCaption: String {
            ShinL10n.tr("settings.voice.privacyCaption", fallback: "Recordings are kept only in memory and deleted after transcription. Cloud engines receive audio or text directly from this device; Shinphony servers never see it. API keys are stored in this device’s Keychain and are not synced or backed up.")
        }
        public static var engineApple: String {
            ShinL10n.tr("settings.voice.engine.apple", fallback: "Apple speech recognition. Runs on this device when the language supports it; no account or key needed.")
        }
        public static var engineOpenAi: String {
            ShinL10n.tr("settings.voice.engine.openAi", fallback: "Any OpenAI-compatible /audio/transcriptions endpoint. Audio goes directly to that provider.")
        }
        public static var engineBailian: String {
            ShinL10n.tr("settings.voice.engine.bailian", fallback: "Qwen-ASR on Alibaba Cloud Model Studio. Strong for Chinese and mixed Chinese–English. Audio goes directly to Alibaba Cloud.")
        }
        public static var engineSoniox: String {
            ShinL10n.tr("settings.voice.engine.soniox", fallback: "Soniox speech-to-text. Audio goes directly to Soniox.")
        }
        public static func autoDeviceLanguage(_ device: String) -> String {
            ShinL10n.trFormat("settings.voice.autoDevice", fallback: "Automatic uses your %@ language.", device)
        }
        public static var autoProviderLanguage: String {
            ShinL10n.tr("settings.voice.autoProvider", fallback: "Automatic lets the provider detect the language.")
        }
        public static var enablePost: String {
            ShinL10n.tr("settings.voice.enablePost", fallback: "Enable post-processing")
        }
        public static var skipPreview: String { ShinL10n.tr("settings.voice.skipPreview", fallback: "Skip preview") }
        public static var pasteKey: String { ShinL10n.tr("settings.voice.pasteKey", fallback: "Paste your key") }
        public static var showKey: String { ShinL10n.tr("settings.voice.showKey", fallback: "Show key") }
        public static var hideKey: String { ShinL10n.tr("settings.voice.hideKey", fallback: "Hide key") }
        public static var custom: String { ShinL10n.tr("settings.voice.custom", fallback: "Custom") }
        public static var addStyle: String { ShinL10n.tr("settings.voice.addStyle", fallback: "Add custom style") }
        public static var newStyle: String { ShinL10n.tr("settings.voice.newStyle", fallback: "New style") }
        public static var editStyle: String { ShinL10n.tr("settings.voice.editStyle", fallback: "Edit style") }
        public static var stylePlaceholder: String {
            ShinL10n.tr("settings.voice.stylePlaceholder", fallback: "For example: Translate into Japanese. Keep code identifiers unchanged.")
        }
        public static var baseURL: String { ShinL10n.tr("settings.voice.baseURL", fallback: "Base URL") }
        public static var model: String { ShinL10n.tr("settings.voice.model", fallback: "Model") }
        public static var apiKey: String { ShinL10n.tr("settings.voice.apiKey", fallback: "API key") }
    }
}
