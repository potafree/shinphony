import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

/// NR-99b criterion 7: the per-computer setup page runs the real (async) setup: it says it is working, ignores a
/// second tap, and shows the outcome from the current profile when setup returns or the reason when it throws.
@MainActor
final class HostKeySetupAsyncUIKitTests: XCTestCase {
    private var method: HostLoginMethod = .password

    private func snapshot() -> HostKeySetupSnapshot {
        HostKeySetupSnapshot(id: "studio", name: "Studio Mac mini", loginMethod: method, usesDeviceKey: method == .deviceKey,
                             supported: true, biometricName: "Face ID", deviceKeyName: nil)
    }

    private func message(_ vc: HostKeySetupViewController) -> String? {
        let cell = vc.tableView.cellForRow(at: IndexPath(row: 1, section: vc.tableView.numberOfSections - 1))
        return (cell?.contentConfiguration as? UIListContentConfiguration)?.text
    }

    func testEnrollRunsOnceShowsProgressThenReady() async throws {
        var runs = 0
        var release: CheckedContinuation<Void, Never>?
        let vc = HostKeySetupViewController(theme: .shinphonyDark, snapshot: { [unowned self] in snapshot() }, enroll: {
            runs += 1
            await withCheckedContinuation { release = $0 }
            self.method = .deviceKey
        })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.activateEnrollment()
        vc.activateEnrollment()
        for _ in 0..<50 where release == nil { await Task.yield() }
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(message(vc), "Setting up the device key…")
        XCTAssertEqual(runs, 1, "a second tap while setup runs does nothing")
        release?.resume()
        await vc.enrollment?.value
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(message(vc), "Device key login is ready.")
        XCTAssertEqual(vc.currentSnapshot.loginMethod, .deviceKey, "the outcome is read from the saved profile")
    }

    func testAFailedSetupSaysWhyAndKeepsPasswordLogin() async throws {
        let vc = HostKeySetupViewController(theme: .shinphonyDark, snapshot: { [unowned self] in snapshot() }, enroll: {
            throw HostKeySetupError.publicKeyConsentCancelled
        })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.activateEnrollment()
        await vc.enrollment?.value
        vc.tableView.layoutIfNeeded()
        XCTAssertEqual(message(vc), HostKeySetupError.publicKeyConsentCancelled.message)
        XCTAssertEqual(vc.currentSnapshot.loginMethod, .password)
    }

    /// #723: the switch starts off, the risk is the setup footer while off, and setup runs with the switch's value.
    func testFaceIDSwitchOffByDefaultAndPassedToSetup() async throws {
        var asked: [Bool] = []
        let risk = "Without Face ID, anyone holding your unlocked iPhone can open Shinphony."
        let snap = HostKeySetupSnapshot(id: "studio", name: "Studio Mac mini", loginMethod: .password,
                                        usesDeviceKey: false, supported: true, biometricName: "Face ID",
                                        deviceKeyName: nil, faceIDRiskText: risk)
        let vc = HostKeySetupViewController(theme: .shinphonyDark, snapshot: { snap },
                                            enrollRequiringFaceID: { asked.append($0) })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.tableView.layoutIfNeeded()
        XCTAssertFalse(vc.requiresFaceID)
        let section = vc.tableView.numberOfSections - 1
        let footer = vc.tableView(vc.tableView, viewForFooterInSection: section) as? UITableViewHeaderFooterView
        let label = footer?.contentView.subviews.compactMap { $0 as? UILabel }.first
        XCTAssertEqual(label?.text, risk)
        vc.activateEnrollment()
        await vc.enrollment?.value
        vc.setRequiresFaceID(true)
        XCTAssertNil(vc.tableView(vc.tableView, viewForFooterInSection: section), "on: no risk footer")
        vc.activateEnrollment()
        await vc.enrollment?.value
        XCTAssertEqual(asked, [false, true])
    }

    /// #723 round 2 (4): passcode only, no Face ID. Off sets up; on explains Face ID is unavailable and sets up nothing.
    func testWithoutFaceIDTheSwitchOnExplainsAndDoesNotSetUp() async throws {
        var asked: [Bool] = []
        let reason = "Face ID isn't set up on this iPhone, so this key can't ask for it."
        let snap = HostKeySetupSnapshot(id: "studio", name: "Studio Mac mini", loginMethod: .password,
                                        usesDeviceKey: false, supported: true, biometricName: "Face ID",
                                        deviceKeyName: nil, faceIDRiskText: "risk", faceIDUnavailableReason: reason)
        let vc = HostKeySetupViewController(theme: .shinphonyDark, snapshot: { snap },
                                            enrollRequiringFaceID: { asked.append($0) })
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        vc.tableView.layoutIfNeeded()
        let section = vc.tableView.numberOfSections - 1
        vc.setRequiresFaceID(true)
        let footer = vc.tableView(vc.tableView, viewForFooterInSection: section) as? UITableViewHeaderFooterView
        let label = footer?.contentView.subviews.compactMap { $0 as? UILabel }.first
        XCTAssertEqual(label?.text, reason)
        XCTAssertEqual(label?.accessibilityIdentifier, "host-key-setup.face-id-unavailable")
        vc.activateEnrollment()
        await vc.enrollment?.value
        XCTAssertEqual(asked, [], "on without Face ID: no setup")
        vc.setRequiresFaceID(false)
        vc.activateEnrollment()
        await vc.enrollment?.value
        XCTAssertEqual(asked, [false], "off: the passcode is enough")
    }
}
#endif
