import Foundation

/// Derived from a probe: iOS has no API that reports the Local Network
/// permission directly. `.notDetermined` means no probe has run (or the
/// caller cancelled one); `.unknown` means a probe ran but no decisive
/// signal arrived within its timeout.
public enum LocalNetworkPermission: String, Sendable, Equatable, CaseIterable {
    case notDetermined
    case granted
    case denied
    case unknown

    /// The Settings path to show after the system denies Local Network
    /// access; `nil` for every other state.
    public var deniedSettingsExplanation: String? {
        guard self == .denied else { return nil }
        return String(
            localized: "shinphony.localNetwork.deniedSettingsExplanation",
            defaultValue: "Shinphony cannot reach this computer because Local Network access was denied for this app. Open Settings > Privacy & Security > Local Network and allow Shinphony, then try connecting again.",
            bundle: .main
        )
    }
}
