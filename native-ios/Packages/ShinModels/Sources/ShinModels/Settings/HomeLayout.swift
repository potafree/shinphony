import Foundation
import ShinL10n

/// How Home presents its sessions (DESIGN.md D4, Settings › Home layout). Both layouts carry the same data, order and
/// actions; only the presentation of Needs You and Continue Working changes. Stored as `shinphony.homeLayout.v1`.
public enum HomeLayout: String, Equatable, Sendable, Codable, CaseIterable {
    /// Snapshot cards (default).
    case cards
    /// Rows.
    case list

    public static let `default`: HomeLayout = .cards

    /// An absent or unknown stored name reads as the default.
    public static func byName(_ name: String?) -> HomeLayout {
        guard let name, let layout = HomeLayout(rawValue: name) else { return .default }
        return layout
    }

    public var title: String {
        switch self {
        case .cards: return L10n.Models.homeLayoutCards
        case .list: return L10n.Models.homeLayoutList
        }
    }
}
