import ShinStore
import TerminalScreen

/// The person's terminal-page preferences as one app composition reads them at launch.
@MainActor
public struct AppPreferences {
    public let defaults: DefaultsStore

    public init(defaults: DefaultsStore) {
        self.defaults = defaults
    }

    /// The saved key bar (order and custom actions), for new terminal pages.
    public func keyBar() async -> KeyBarSettingsSnapshot {
        await DefaultsKeyBarSettingsStore(store: defaults).loadKeyBarSettings()
    }

    /// The key bar editor's model, loaded and saving to the same store.
    public func keyBarModel() async -> KeyBarSettingsModel {
        let model = KeyBarSettingsModel()
        await model.load(from: DefaultsKeyBarSettingsStore(store: defaults))
        return model
    }
}
