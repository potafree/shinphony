import Foundation
#if canImport(UIKit)
import HostRender
import ServerUI
import ShinDesign
import UIKit
import XCTest

/// NR-99b criterion 6: the per-key "Always ask" switch waits for Face ID through an async gate. The switch is off
/// limits while the prompt is up, the setting changes only after a yes, and a no puts the switch back.
@MainActor
final class AsyncDeviceKeyGateUIKitTests: XCTestCase {
    final class WaitingGate: AsyncDeviceKeyGate {
        var answer = true
        private(set) var asks: [String] = []
        private(set) var saved: [Bool] = []
        private(set) var syncCalls = 0
        private var waiting: CheckedContinuation<Void, Never>?

        func authenticate(reason: String) -> Bool {
            syncCalls += 1
            return false
        }

        func authenticateAsync(reason: String) async -> Bool {
            asks.append(reason)
            await withCheckedContinuation { waiting = $0 }
            return answer
        }

        func release() {
            waiting?.resume()
            waiting = nil
        }

        var isWaiting: Bool { waiting != nil }

        func setAlwaysAsk(_ value: Bool, forKeyID keyID: String) { saved.append(value) }
    }

    private func page(_ gate: WaitingGate) throws -> (DeviceKeyDetailViewController, ShinSwitchRow) {
        let detail = DeviceKeyDetail(
            id: "se-p256:0123abcd-0000-4000-8000-00000000beef", name: "Mac mini · This device", typeLabel: "Device key",
            fingerprint: "SHA256:AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA", publicKeyLine: "ecdsa-sha2-nistp256 AAAA",
            installedOn: ["Mac mini"], isFaceIdProtected: true, alwaysAsk: false, privateKeyAvailable: true)
        let vc = DeviceKeyDetailViewController(theme: .shinphonyDark, detail: detail, gate: gate, onImportAgain: {})
        _ = HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        let row = try XCTUnwrap(find(vc.view, "device-key-detail.always-ask") as? ShinSwitchRow)
        return (vc, row)
    }

    private func find(_ root: UIView, _ id: String) -> UIView? {
        if root.accessibilityIdentifier == id { return root }
        for sub in root.subviews { if let hit = find(sub, id) { return hit } }
        return nil
    }

    private func settle(_ gate: WaitingGate) async {
        for _ in 0..<50 where !gate.isWaiting { await Task.yield() }
    }

    func testTheSwitchWaitsForFaceIDAndSavesOnlyAfterYes() async throws {
        let gate = WaitingGate()
        let (vc, row) = try page(gate)
        row.setRowOn(true)
        await settle(gate)
        XCTAssertEqual(gate.asks, ["Change the Face ID setting for this key"])
        XCTAssertFalse(row.isEnabled, "no second toggle while Face ID is up")
        XCTAssertEqual(gate.saved, [], "nothing is saved before the answer")
        gate.release()
        await vc.pendingGate?.value
        XCTAssertEqual(gate.saved, [true])
        XCTAssertTrue(row.isRowOn)
        XCTAssertTrue(row.isEnabled)
        XCTAssertEqual(gate.syncCalls, 0, "the synchronous gate is never used when the async one exists")
    }

    func testADeniedOrCancelledFaceIDPutsTheSwitchBack() async throws {
        let gate = WaitingGate()
        gate.answer = false
        let (vc, row) = try page(gate)
        row.setRowOn(true)
        await settle(gate)
        gate.release()
        await vc.pendingGate?.value
        XCTAssertEqual(gate.saved, [])
        XCTAssertFalse(row.isRowOn)
        XCTAssertTrue(row.isEnabled)
        XCTAssertEqual(gate.asks.count, 1, "putting the switch back does not ask again")
    }
}
#endif
