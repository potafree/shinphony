import ShinConnect
import ShinKit
import ShinKitTesting
import XCTest

/// #735: `connect.ssh_failed` names which stored credential failed and why, in fixed codes and numbers only (TR4).
final class CredentialFailureDetailTests: XCTestCase {
    func testTheDetailIsRecordedWithSshFailed() throws {
        let sink = RecordingTraceSink()
        let failure = ConnectFailure(hop: .target, stage: .session, cause: .keyUnavailable, detail: CredentialFailureDetail(
            source: "device_key", reason: "key_unusable", status: -25300, prompted: true))
        failure.record(into: sink, flow: .terminal, attempt: 1, retrying: false)
        let data = try XCTUnwrap(sink.entries.first?.data)
        XCTAssertEqual(data["cause"], .string("key_unavailable"))
        XCTAssertEqual(data["key_src"], .string("device_key"))
        XCTAssertEqual(data["key_fail"], .string("key_unusable"))
        XCTAssertEqual(data["status"], .int(-25300))
        XCTAssertEqual(data["prompt"], .bool(true))
    }

    func testWithoutADetailTheRecordIsUnchanged() throws {
        let sink = RecordingTraceSink()
        ConnectFailure(hop: .target, stage: .session, cause: .refused)
            .record(into: sink, flow: .terminal, attempt: 1, retrying: false)
        XCTAssertEqual(Set(try XCTUnwrap(sink.entries.first?.data).keys), ["flow", "stage", "cause", "attempt"])
    }

    func testAnythingThatIsNotAFixedCodeBecomesOther() {
        let detail = CredentialFailureDetail(source: "device_key", reason: "se-p256:6F1C-UUID")
        XCTAssertEqual(detail.reason, "other", "never an id")
        XCTAssertEqual(CredentialFailureDetail(source: "Studio host", reason: "absent").source, "other")
        XCTAssertEqual(CredentialFailureDetail(source: "imported_key", reason: "").reason, "other")
    }

    func testARetriedFailureKeepsItsDetail() {
        let detail = CredentialFailureDetail(source: "imported_key", reason: "absent")
        let failure = ConnectFailure(hop: .target, stage: .session, cause: .keyUnavailable, detail: detail)
        XCTAssertEqual(failure.markedRetried().detail, detail)
    }
}
