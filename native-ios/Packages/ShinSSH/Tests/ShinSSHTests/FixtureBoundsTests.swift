import Foundation
import XCTest

#if os(macOS)

/// FU-SSHHANG: fixture subprocesses and timeouts fail the test with a
/// message instead of hanging the run.
final class FixtureBoundsTests: ShinSSHTestCase {
    func testRunToolKillsAToolThatOutlivesItsDeadline() throws {
        let t0 = Date()
        XCTAssertThrowsError(try TestSSHD.runTool("/bin/sleep", ["30"], timeout: 1)) { error in
            XCTAssertTrue("\(error)".contains("did not finish within 1 s"), "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }

    func testRunToolFailsWhenTheOutputPipeOutlivesTheTool() throws {
        let t0 = Date()
        XCTAssertThrowsError(try TestSSHD.runTool("/bin/sh", ["-c", "sleep 30 & echo started"], timeout: 1)) { error in
            XCTAssertTrue("\(error)".contains("output pipe"), "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 5)
    }

    func testRunToolStillReturnsOutputAndStatus() throws {
        XCTAssertEqual(try TestSSHD.runTool("/bin/echo", ["ok"]), "ok\n")
        XCTAssertThrowsError(try TestSSHD.runTool("/usr/bin/false", []))
    }

    func testWithTimeoutReturnsEvenWhenTheBodyIgnoresCancellation() async throws {
        let t0 = Date()
        do {
            _ = try await withTimeout(0.5) { () -> Int in
                Thread.sleep(forTimeInterval: 5)
                return 1
            }
            XCTFail("no timeout")
        } catch {
            XCTAssertTrue("\(error)".contains("timed out after 0.5 s"), "\(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(t0), 3)
    }

    func testWithTimeoutPassesValueAndError() async throws {
        let v = try await withTimeout(5) { 42 }
        XCTAssertEqual(v, 42)
        do {
            _ = try await withTimeout(5) { () -> Int in throw CocoaError(.fileNoSuchFile) }
            XCTFail("error swallowed")
        } catch {
            XCTAssertEqual((error as? CocoaError)?.code, .fileNoSuchFile)
        }
    }

    func testWatchdogIsInstalledAndStdoutIsLineBuffered() {
        XCTAssertNotEqual(stdout.pointee._flags & Int16(__SLBF), 0, "stdout is not line-buffered")
    }

    /// Manual check of the watchdog report (FU-SSHHANG STATE): run with
    /// `SHINSSH_WATCHDOG_SELFTEST=1 SHINSSH_TEST_HANG_SECONDS=3`.
    func testWatchdogSelfTestHangs() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SHINSSH_WATCHDOG_SELFTEST"] == "1",
                          "watchdog self-test: set SHINSSH_WATCHDOG_SELFTEST=1")
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/sleep")
        child.arguments = ["60"]
        try child.run()
        Thread.sleep(forTimeInterval: 60)
    }
}
#endif
