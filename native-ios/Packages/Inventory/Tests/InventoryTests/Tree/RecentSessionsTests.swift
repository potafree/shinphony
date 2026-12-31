import Foundation
import XCTest
@testable import Inventory

final class RecentSessionsTests: XCTestCase {
    private func c(
        _ id: String, at: Int = 0, needsYou: Bool = false, connected: Bool = false,
        server: String = "a"
    ) -> RecentCandidate {
        RecentCandidate(
            id: id, serverId: server,
            focusedAt: Date(timeIntervalSince1970: 1763196000 + TimeInterval(at * 60)),
            needsYou: needsYou, connected: connected)
    }

    private func ids(_ list: [RecentCandidate]) -> [String] { list.map(\.id) }

    func testRecentNeedsYouThenConnectedThenRestEachByRecency() {
        let open = [
            c("old-live", at: 1, connected: true),
            c("new-offline", at: 9),
            c("blocked-offline", at: 0, needsYou: true),
            c("new-live", at: 8, connected: true),
            c("current", at: 10, connected: true),
        ]
        XCTAssertEqual(ids(recencyOrder(open, currentId: "current")), [
            "blocked-offline", "new-live", "old-live", "new-offline",
        ])
        XCTAssertEqual(ids(recentSessions(open, currentId: "current")), [
            "blocked-offline", "new-live", "old-live", "new-offline",
        ])
    }

    func testRecentAtMostFourRowsAndNeverCurrent() {
        let open = (0..<7).map { c("t\($0)", at: $0) }
        XCTAssertEqual(ids(recentRows(open, currentId: "t6")), ["t5", "t4", "t3", "t2"])
        XCTAssertEqual(ids(recentSessions(open, currentId: "t6")), ["t5", "t4", "t3", "t2"])
    }

    func testRecentHiddenBelowTwoRows() {
        XCTAssertEqual(recentRows([c("a"), c("b")], currentId: "a"), [])
        XCTAssertEqual(ids(recentRows([c("a"), c("b", at: 2), c("c", at: 1)], currentId: "a")), ["b", "c"])
        XCTAssertEqual(recentRows([c("only")], currentId: "only"), [])
        XCTAssertEqual(recentRows([], currentId: nil), [])
    }

    func testRecentLegacyHiddenBelowThreeOpenTabs() {
        XCTAssertEqual(recentSessions([c("a"), c("b")], currentId: "a"), [])
        XCTAssertEqual(
            ids(recentSessions([c("a"), c("b", at: 2), c("c", at: 1)], currentId: "a")),
            ["b", "c"])
    }

    func testRecentShowsHostOnlyWithMoreThanOneComputer() {
        XCTAssertEqual(recentShowsHost(1), false)
        XCTAssertEqual(recentShowsHost(2), true)
        XCTAssertEqual(recentShowsHost(0), false)
    }

    func testRecentPaletteOrderKeepsEveryTabCurrentLast() {
        let open = [
            c("current", at: 9, connected: true),
            c("a", at: 1),
            c("b", at: 2, connected: true),
        ]
        XCTAssertEqual(ids(recencyOrder(open, currentId: "current")), ["b", "a"])
    }

    func testRecentPreviousPrefersRememberedElseLatestOther() {
        let open = [c("a", at: 1), c("b", at: 5), c("c", at: 3)]
        XCTAssertEqual(previousSessionId(open, currentId: "b"), "c")
        XCTAssertEqual(previousSessionId(open, currentId: "b", rememberedId: "a"), "a")
        XCTAssertEqual(previousSessionId(open, currentId: "b", rememberedId: "gone"), "c")
        XCTAssertNil(previousSessionId([c("a")], currentId: "a"))
    }

    func testRecentRowsExcludeNeedsYou() {
        let open = [
            c("asking", at: 20, needsYou: true, connected: true),
            c("live", at: 1, connected: true),
            c("offline", at: 9),
            c("current", at: 10, connected: true),
        ]
        XCTAssertEqual(ids(recentRows(open, currentId: "current")), ["live", "offline"])
    }

    func testRecentRowsHiddenWhenOnlyNeedsYouRemains() {
        let open = [
            c("asking", at: 20, needsYou: true),
            c("live", at: 1, connected: true),
            c("current", at: 10, connected: true),
        ]
        XCTAssertEqual(recentRows(open, currentId: "current"), [])
    }

    func testRecentRowsConnectedBeforeOfflineByRecency() {
        let open = [
            c("new-offline", at: 30),
            c("old-live", at: 1, connected: true),
            c("new-live", at: 20, connected: true),
            c("current", at: 40, connected: true),
        ]
        XCTAssertEqual(ids(recentRows(open, currentId: "current")), [
            "new-live", "old-live", "new-offline",
        ])
    }

    func testRecentRowsTieKeepsTabOrder() {
        let open = [
            c("current", at: 9, connected: true),
            c("first", at: 5, connected: true),
            c("second", at: 5, connected: true),
            c("third", at: 5),
        ]
        XCTAssertEqual(ids(recentRows(open, currentId: "current")), [
            "first", "second", "third",
        ])
    }

    func testRecentRowsAcrossComputersKeepServerId() {
        let open = [
            c("here", at: 1, connected: true, server: "a"),
            c("there", at: 5, connected: true, server: "b"),
            c("current", at: 9, connected: true, server: "a"),
        ]
        let rows = recentRows(open, currentId: "current")
        XCTAssertEqual(ids(rows), ["there", "here"])
        XCTAssertEqual(rows.map(\.serverId), ["b", "a"])
    }

    func testRecentRowsAtMostFour() {
        let open = (0..<8).map { c("t\($0)", at: $0, connected: true) }
        let rows = recentRows(open, currentId: "t7")
        XCTAssertEqual(rows.count, 4)
        XCTAssertEqual(ids(rows), ["t6", "t5", "t4", "t3"])
    }

    func testRecentRowsNeedsYouDoesNotJumpPreviousQueue() {
        let open = [
            c("asking", at: 50, needsYou: true),
            c("latest", at: 10),
            c("current", at: 5),
        ]
        XCTAssertEqual(previousSessionId(open, currentId: "current"), "asking")
        XCTAssertEqual(previousSessionId(open, currentId: "asking"), "latest")
    }

    func testRecentRowsExactlyTwoShows() {
        let open = [c("a", at: 1), c("b", at: 2), c("current", at: 3)]
        XCTAssertEqual(ids(recentRows(open, currentId: "current")), ["b", "a"])
    }
}
