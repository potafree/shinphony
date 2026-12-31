import Foundation
import Inventory
import ShinModels
import ShinDesign
import ShinL10n
import ShinHcFormat

/// How the capsule enters: a spring from the top, or a fade under Reduce Motion.
public enum NeedsYouCapsuleEntranceKind: Equatable, Sendable {
    case spring
    case fade

    public static func kind(reduceMotion: Bool) -> NeedsYouCapsuleEntranceKind {
        reduceMotion ? .fade : .spring
    }
}

/// The words and marks one announcement shows on the capsule. Pure, so the
/// text rules are testable without UIKit; the view applies them verbatim.
public struct NeedsYouCapsulePresentation: Equatable, Sendable {
    public var markText: String
    public var headlineText: String
    public var messageText: String?
    public var accessibilityLabel: String
    public var accessibilityHint: String
    public var opensList: Bool
    public var sessionId: String
    /// Stable per shown announcement: re-showing the same announcement keeps
    /// the key, a newer one changes it. Drives the one-haptic-per-announcement rule.
    public var identityKey: String

    public static func make(_ announcement: NeedsYouAnnouncement) -> NeedsYouCapsulePresentation {
        let newest = announcement.newest
        let headline = announcement.title.isEmpty ? announcement.headline
            : announcement.multiple ? "\(announcement.headline) · \(announcement.title)"
            : "\(announcement.title) · \(L10n.Home.needsYouState)"
        let message = announcement.message.map(homeHcDisplayText).flatMap {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0
        }
        let mark: String
        if announcement.multiple {
            mark = "\(announcement.pending.count)"
        } else if let known = ShinAgentMarkInfo.known(newest.conversation.agent) {
            mark = known.monogram
        } else {
            mark = String(needsYouAgentWord(newest.conversation.agent).prefix(2))
        }
        let ids = announcement.pending.map { "\($0.id)@\(Self.stamp(of: $0))" }.joined(separator: ",")
        let accessibleHeadline = if announcement.multiple { announcement.headline }
            else { [headline, SessionDisplayTitle.secondaryHarness(SessionDisplayTitle.harnessAliases(newest.conversation.agent).first,
                                                                  beside: announcement.title)].compactMap { $0 }.joined(separator: ", ") }
        return NeedsYouCapsulePresentation(
            markText: mark,
            headlineText: headline,
            messageText: message,
            accessibilityLabel: message.map { L10n.Inventory.spokenQuestion(accessibleHeadline, $0) } ?? accessibleHeadline,
            accessibilityHint: announcement.opensList ? L10n.Home.capsuleOpensList : L10n.Home.capsuleOpensSession,
            opensList: announcement.opensList,
            sessionId: newest.id,
            identityKey: "\(ids)|\(announcement.spoken)"
        )
    }

    private static func stamp(of entry: AgentEntry) -> String {
        guard let since = entry.conversation.since else { return "" }
        return String(Int((since.timeIntervalSince1970 * 1000).rounded()))
    }
}
