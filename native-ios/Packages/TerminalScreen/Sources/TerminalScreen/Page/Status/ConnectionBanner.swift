import AppCore
import Foundation
import ShinL10n

/// The connection status line above the terminal canvas. It takes its own place in the layout and never covers the
/// terminal; it is the page's only way to show connection state, so nothing local is written into the terminal (M97).
public struct ConnectionBanner: Equatable, Sendable {
    public enum Tone: Sendable, Equatable {
        case progress
        case attention
        case failure
    }

    public var message: String
    public var tone: Tone
    /// The Retry action's title; nil while a connect is under way.
    public var retryTitle: String?

    public init(message: String, tone: Tone, retryTitle: String?) {
        self.message = message
        self.tone = tone
        self.retryTitle = retryTitle
    }

    /// Nil when the session is connected. `peer` is the session's computer as saved; with it a connect that cannot
    /// reach the computer names it and the cause, while it retries and when it has failed (#740).
    public static func make(for session: OpenSession, peer: SessionPeer? = nil) -> ConnectionBanner? {
        switch session.status {
        case .connected:
            return nil
        case .connecting, .reconnecting:
            if let line = session.retryingLine(peer: peer) {
                // A round failed: the warning tone, never the tone of a connect that is going well.
                return ConnectionBanner(message: line, tone: .attention, retryTitle: nil)
            }
            return ConnectionBanner(message: progressMessage(session, peer: peer), tone: .progress, retryTitle: nil)
        case .needsUser:
            return ConnectionBanner(message: L10n.Terminal.bannerSignIn, tone: .attention, retryTitle: L10n.Terminal.bannerSignInAction)
        case .disconnected:
            if session.userDisconnected {
                return ConnectionBanner(message: L10n.Terminal.bannerDisconnected, tone: .attention, retryTitle: L10n.Common.reconnect)
            }
            return ConnectionBanner(message: L10n.Terminal.bannerNotConnected, tone: .attention, retryTitle: L10n.Common.retry)
        case .failed:
            return ConnectionBanner(
                message: session.unreachableLine(peer: peer) ?? failureMessage(session.failure), tone: .failure,
                retryTitle: L10n.Common.retry)
        }
    }

    /// "Connecting to {host}…" while the computer is known, the plain line when it is not.
    private static func progressMessage(_ session: OpenSession, peer: SessionPeer?) -> String {
        let connecting = session.status == .connecting
        let host = peer?.host.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if host.isEmpty { return connecting ? L10n.Terminal.bannerConnecting : L10n.Terminal.bannerReconnecting }
        return connecting ? L10n.Terminal.bannerConnectingTo(host) : L10n.Terminal.bannerReconnectingTo(host)
    }

    static func failureMessage(_ failure: SessionFailure?) -> String {
        switch failure {
        case .connect?: return L10n.Terminal.bannerCouldNotConnect
        case .targetUnconfirmed?: return L10n.Terminal.bannerNoAnswer
        case .targetGone?: return L10n.Terminal.bannerSessionEnded
        case .identity?: return L10n.Terminal.bannerIdentity
        case .serverMissing?: return L10n.Terminal.bannerServerMissing
        case .link?: return L10n.Terminal.bannerLink
        case nil: return L10n.Terminal.bannerLost
        }
    }
}
