import Foundation
import ShinModels
import XCTest
@testable import Sessions

final class HcResolveTests: XCTestCase {
    private let binary = String(repeating: "a", count: 64)

    private func hint(event: String = "event-1") -> RemoteSessionTarget {
        RemoteSessionTarget(
            manager: .hc, name: "hc task",
            notificationEvent: event, notificationBinary: binary,
            displayName: "Task")
    }

    private func reply(
        route: String = "event-1", binary: String? = nil,
        terminalOnly: Bool? = nil, address: String = "t1mn", created: Int? = 100
    ) -> String {
        var hc: [String: Any] = [
            "address": address,
            "coreId": "core-a",
            "pid": 42,
            "socket": "/private/local-only",
            "session": "default",
        ]
        if let created { hc["createdMs"] = created }
        var value: [String: Any] = [
            "multiplexer": "hc",
            "route": terminalOnly == true ? "" : route,
            "binary": terminalOnly == true ? "" : (binary ?? self.binary),
            "hc": hc,
        ]
        if let terminalOnly { value["terminalOnly"] = terminalOnly }
        let data = try! JSONSerialization.data(withJSONObject: value)
        return String(decoding: data, as: UTF8.self)
    }

    func testParseResolvedSuppliesHostValidatedIdentity() {
        let resolved = HcNotificationResolve.parseResolved(reply(), hint: hint())
        XCTAssertEqual(resolved?.name, "t1mn")
        XCTAssertEqual(resolved?.hcCoreId, "core-a")
        XCTAssertEqual(resolved?.hcCreatedMs, 100)
        XCTAssertEqual(resolved?.hcPid, 42)
        XCTAssertEqual(resolved?.notificationEvent, "event-1")
        XCTAssertEqual(resolved?.displayName, "Task")
        XCTAssertTrue(resolved?.hasHcIdentity ?? false)
    }

    func testParseResolvedRejectsRouteOrBinaryMismatch() {
        XCTAssertNil(HcNotificationResolve.parseResolved(reply(route: "other"), hint: hint()))
        XCTAssertNil(HcNotificationResolve.parseResolved(
            reply(binary: String(repeating: "b", count: 64)), hint: hint()))
        XCTAssertNil(HcNotificationResolve.parseResolved("noise", hint: hint()))
        XCTAssertNil(HcNotificationResolve.parseResolved(
            String(repeating: "x", count: 8193), hint: hint()))
    }

    func testParseResolvedTerminalOnlyDropsNotificationRoute() {
        let resolved = HcNotificationResolve.parseResolved(
            reply(terminalOnly: true), hint: hint())
        XCTAssertEqual(resolved?.name, "t1mn")
        XCTAssertNil(resolved?.notificationEvent)
        XCTAssertNil(resolved?.notificationBinary)
        let mismatched = reply(terminalOnly: true).replacingOccurrences(
            of: "\"route\":\"\"", with: "\"route\":\"event-1\"")
        XCTAssertNil(HcNotificationResolve.parseResolved(mismatched, hint: hint()))
    }

    func testResolveAnswerGoneMarkerAndUnreadableThrows() throws {
        let gone = try HcNotificationResolve.resolveAnswer(
            " \(HcNotificationResolve.goneMarker) ", hint: hint())
        XCTAssertEqual(gone, .gone)
        let found = try HcNotificationResolve.resolveAnswer(reply(), hint: hint())
        guard case .resolved(let target) = found else {
            return XCTFail("expected resolved, got \(found)")
        }
        XCTAssertEqual(target.name, "t1mn")
        XCTAssertThrowsError(try HcNotificationResolve.resolveAnswer("noise", hint: hint())) {
            XCTAssertEqual($0 as? HcResolveError, .noAnswer)
        }
    }

    func testSameTerminalNilSafe() {
        let a = RemoteSessionTarget(
            manager: .hc, name: "t2", hcCoreId: "core", hcCreatedMs: 5)
        XCTAssertTrue(HcNotificationResolve.sameTerminal(a, a))
        XCTAssertFalse(HcNotificationResolve.sameTerminal(a, nil))
        XCTAssertFalse(HcNotificationResolve.sameTerminal(nil, a))
        XCTAssertFalse(HcNotificationResolve.sameTerminal(nil, nil))
    }
}
