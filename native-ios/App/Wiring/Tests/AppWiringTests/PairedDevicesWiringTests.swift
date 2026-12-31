import AppWiring
import Foundation
import SettingsUI
import ShinModels
import ShinPairing
import XCTest

/// NR-99b criterion 7: Paired Devices shows the computer's pairing list (model non-nil) and Remove retires on it.
@MainActor
final class PairedDevicesWiringTests: XCTestCase {
    private func report(_ profiles: [String], own: String = "own") -> HostPairingsReport {
        HostPairingsReport(
            hostId: "ssh-pair-1", ownProfile: own,
            pairings: ([own] + profiles).compactMap {
                HostPairing.parse(.object(["profile": .string($0), "lane": .string("production"),
                                           "private": .bool(true), "thisPhone": .bool(false)]))
            },
            afterNewPairing: false)
    }

    func testACachedReportGivesTheSheetWithoutReachingTheComputer() async throws {
        let board = HostPairingsBoard()
        board.put(report(["other-a"]))
        let page = await PairedDevicesWiring.page(
            hostId: "ssh-pair-1", hostName: "Mac mini", board: board,
            read: { _ in XCTFail("no reach with a cached list"); return nil }, retire: nil)
        XCTAssertNotNil(page.model)
        XCTAssertEqual(page.model?.rows.map(\.profile), ["other-a"])
        XCTAssertNil(page.note)
    }

    func testWithoutACachedReportACheckReadsTheListAndRemoveRetiresOnTheComputer() async throws {
        let board = HostPairingsBoard()
        let full = report(["other-a", "other-b"])
        let after = report(["other-b"])
        let page = await PairedDevicesWiring.page(
            hostId: "ssh-pair-1", hostName: "Mac mini", board: board,
            read: { _ in full },
            retire: { hostId, profiles in
                XCTAssertEqual(hostId, "ssh-pair-1")
                XCTAssertEqual(profiles, ["other-a"])
                return after
            })
        let model = try XCTUnwrap(page.model)
        XCTAssertEqual(board.report("ssh-pair-1"), full)
        model.toggle("other-a")
        XCTAssertEqual(model.selectedProfiles, ["other-a"])
        model.requestRemove()
        await model.confirmRemove()
        XCTAssertTrue(model.isClosed)
        XCTAssertEqual(board.report("ssh-pair-1"), after, "the board keeps the list after the removal")
    }

    func testAFailedReadSaysWhyWithoutAModel() async {
        let page = await PairedDevicesWiring.page(
            hostId: "ssh-pair-1", hostName: nil, board: HostPairingsBoard(),
            read: { _ in throw NotificationInstallError(code: "connection_failed") }, retire: nil)
        XCTAssertNil(page.model)
        XCTAssertEqual(page.note, "The pairing list could not be read (connection_failed).")
    }
}
