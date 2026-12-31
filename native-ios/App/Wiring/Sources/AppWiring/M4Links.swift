import Foundation
import ShinRouting

/// System URL entry (NR-99): `shinphony://ssh-pair#<invitation>` opens pairing and
/// `shinphony://activity?host=…` opens the host's Live Activity tap. Anything else lands on Home and is reported
/// as not handled, including the retired `shinphony://screen-host/start` desktop handoff (D6: every Remote
/// screen session goes through Hook over SSH).
@MainActor
public final class AppLinkHandler {
    private let presentPairing: (String) -> Void
    private let openActivity: (ActivityLink) -> Void
    private let showUnsupported: () -> Void

    public init(
        presentPairing: @escaping (String) -> Void,
        openActivity: @escaping (ActivityLink) -> Void,
        showUnsupported: @escaping () -> Void
    ) {
        self.presentPairing = presentPairing
        self.openActivity = openActivity
        self.showUnsupported = showUnsupported
    }

    @discardableResult
    public func open(_ url: URL) -> Bool {
        switch decideLink(url) {
        case let .home(.pairingLink(text)):
            presentPairing(text)
            return true
        case let .home(.activityLink(link)):
            openActivity(link)
            return true
        default:
            showUnsupported()
            return false
        }
    }
}
