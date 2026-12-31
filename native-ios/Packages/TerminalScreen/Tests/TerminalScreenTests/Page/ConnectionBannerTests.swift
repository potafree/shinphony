import AppCore
import AppCoreTesting
import XCTest
@testable import TerminalScreen

/// #740 point 1: the terminal's status line names the computer and the cause, during the retries and at the end.
final class ConnectionBannerTests: XCTestCase {
    private let peer = SessionPeer(host: "mini.local", port: 22, isLocal: true, device: "iPhone")

    private func session(_ status: SessionStatus, failure: String? = nil, retrying: String? = nil) -> OpenSession {
        var session = OpenSession(id: "s", serverID: "m", title: "t", status: status,
                                  failure: failure.map { .connect(testSessionConnectFailure($0)) })
        session.retrying = retrying.map(testSessionConnectFailure)
        return session
    }

    func testConnectFailureBannerNamesCause() {
        XCTAssertEqual(
            ConnectionBanner.make(for: session(.failed, failure: "dns"), peer: peer),
            ConnectionBanner(message: "Can't find mini.local", tone: .failure, retryTitle: "Retry"))
        XCTAssertEqual(
            ConnectionBanner.make(for: session(.failed, failure: "refused"), peer: peer)?.message,
            "mini.local refused the connection")
        XCTAssertEqual(
            ConnectionBanner.make(for: session(.failed, failure: "unreachable"), peer: peer)?.message,
            "Can't reach mini.local")
    }

    /// Review round 1: a connect that is failing rounds is never shown in the tone of one that is going well.
    func testToneFollowsTheState() {
        func tone(_ status: SessionStatus, failure: String? = nil, retrying: String? = nil) -> ConnectionBanner.Tone? {
            ConnectionBanner.make(for: session(status, failure: failure, retrying: retrying), peer: peer)?.tone
        }
        XCTAssertNil(tone(.connected))
        XCTAssertEqual(tone(.connecting), .progress)
        XCTAssertEqual(tone(.reconnecting), .progress)
        XCTAssertEqual(tone(.connecting, retrying: "dns"), .attention)
        XCTAssertEqual(tone(.reconnecting, retrying: "unreachable"), .attention)
        XCTAssertEqual(tone(.connecting, retrying: "refused"), .attention)
        // A cause without its own line keeps the plain progress banner.
        XCTAssertEqual(tone(.connecting, retrying: "reset"), .progress)
        XCTAssertEqual(tone(.failed, failure: "dns"), .failure)
        XCTAssertEqual(tone(.failed, failure: "auth_rejected"), .failure)
        XCTAssertEqual(tone(.disconnected), .attention)
        XCTAssertEqual(tone(.needsUser(.target)), .attention)
    }

    func testOtherCausesAndAnUnknownComputerKeepTheGeneralLine() {
        XCTAssertEqual(
            ConnectionBanner.make(for: session(.failed, failure: "auth_rejected"), peer: peer)?.message,
            "Couldn't connect")
        XCTAssertEqual(
            ConnectionBanner.make(for: session(.failed, failure: "dns"), peer: nil)?.message,
            "Couldn't connect")
        XCTAssertEqual(ConnectionBanner.make(for: session(.failed, failure: "dns"))?.message,
                       "Couldn't connect")
    }

    func testTheCauseIsShownWhileTheConnectRetries() {
        for status in [SessionStatus.connecting, .reconnecting] {
            XCTAssertEqual(
                ConnectionBanner.make(for: session(status, retrying: "dns"), peer: peer),
                ConnectionBanner(message: "Can't find mini.local. Retrying…", tone: .attention, retryTitle: nil))
        }
        // Before any round failed, and for a cause without its own line, the banner names the computer it reaches.
        XCTAssertEqual(ConnectionBanner.make(for: session(.connecting), peer: peer)?.message, "Connecting to mini.local…")
        XCTAssertEqual(ConnectionBanner.make(for: session(.reconnecting, retrying: "reset"), peer: peer)?.message,
                       "Reconnecting to mini.local…")
        // A session that is not connecting never shows an old cause.
        XCTAssertNil(ConnectionBanner.make(for: session(.connected, retrying: "dns"), peer: peer))
    }
}
