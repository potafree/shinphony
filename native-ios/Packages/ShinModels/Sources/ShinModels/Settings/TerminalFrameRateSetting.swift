import Foundation
import ShinL10n

/// The terminal draw frame rate choice (Settings ▸ Terminal ▸ Performance):
/// Auto follows the display, or a fixed 30 / 60 / 120 Hz. The App maps the
/// choice onto the terminal renderer.
public enum TerminalFrameRateSetting: String, Equatable, Sendable, CaseIterable {
    case auto
    case fps60 = "60"
    case fps120 = "120"
    case fps30 = "30"

    public var label: String {
        switch self {
        case .auto: return L10n.Settings.frameRateAuto
        case .fps60: return "60"
        case .fps120: return "120"
        case .fps30: return "30"
        }
    }

    public var detail: String {
        switch self {
        case .auto: return L10n.Settings.frameRateAutoDetail
        case .fps60: return L10n.Settings.frameRate60Detail
        case .fps120: return L10n.Settings.frameRate120Detail
        case .fps30: return L10n.Settings.frameRate30Detail
        }
    }

    /// The frames per second the renderer should use, or nil for Auto.
    public var framesPerSecond: Int? {
        switch self {
        case .auto: return nil
        case .fps60: return 60
        case .fps120: return 120
        case .fps30: return 30
        }
    }
}
