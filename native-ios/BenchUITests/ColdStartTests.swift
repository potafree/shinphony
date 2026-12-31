import XCTest

/// SP-12 external cold-start harness (L6, spike_plan §4.2): launch any
/// app by bundle id, time from launch request to the "terminal ready"
/// accessibility marker appearing, repeat with the process killed
/// between runs, and print one `BENCH_JSON {...}` line per run plus a
/// summary line (trimmed mean: drop highest/lowest, per §4.2).
///
/// Configuration comes from the test-runner environment (scheme env
/// vars or `measure_cold_start.sh`):
///   BENCH_APP_BUNDLE_ID   app to launch (default: the spike app)
///   BENCH_READY_ID        ready marker identifier (default: terminal-ready)
///   BENCH_ITERATIONS      cold starts (default: 10)
///   BENCH_INTERVAL_S      spacing between cold starts (default: 20)
///   BENCH_READY_TIMEOUT_S per-run ready timeout (default: 30)
///   BENCH_PROBE_ECHO      1 to also type a character after ready
///   BENCH_PROBE_CHAR      probe character (default: x)
///
/// Real-device/simulator runs are tier B/D (Astra); tier A only proves
/// this target compiles (`xcodebuild build-for-testing`).
final class ColdStartTests: XCTestCase {

    func testColdStartToTerminalReady() throws {
        continueAfterFailure = false
        let config = try BenchConfig(environment: ProcessInfo.processInfo.environment)
        var samplesMs: [Double] = []

        for index in 0..<config.iterations {
            let app = XCUIApplication(bundleIdentifier: config.bundleId)
            if app.state != .notRunning {
                app.terminate()
                XCTAssertTrue(
                    app.wait(for: .notRunning, timeout: 10),
                    "app \(config.bundleId) did not terminate before run \(index)"
                )
            }

            let start = Date()
            app.launch()
            let launchedMs = Date().timeIntervalSince(start) * 1000

            let ready = app.descendants(matching: .any)
                .matching(identifier: config.readyId).firstMatch
            XCTAssertTrue(
                ready.waitForExistence(timeout: config.readyTimeoutS),
                "ready marker '\(config.readyId)' never appeared for \(config.bundleId)"
            )
            let readyMs = Date().timeIntervalSince(start) * 1000

            var echoMs: Double?
            if config.probeEcho {
                echoMs = probeEcho(app: app, ready: ready, config: config, start: start)
            }

            let line = config.runJSON(index: index, launchedMs: launchedMs, readyMs: readyMs, echoMs: echoMs)
            print("BENCH_JSON \(line)")
            let runAttachment = XCTAttachment(string: line)
            runAttachment.name = "cold-start-run-\(index)"
            add(runAttachment)
            samplesMs.append(readyMs)

            app.terminate()
            if index + 1 < config.iterations, config.intervalS > 0 {
                Thread.sleep(forTimeInterval: config.intervalS)
            }
        }

        let summary = config.summaryJSON(samplesMs: samplesMs)
        print("BENCH_JSON \(summary)")
        let attachment = XCTAttachment(string: summary)
        attachment.name = "cold-start-summary"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(samplesMs.isEmpty, "no cold-start samples collected")
    }

    /// Best-effort echo probe: tap the ready element, type the probe
    /// character, and wait for an element whose label contains it.
    /// Returns milliseconds from cold start to the echo appearing, or
    /// nil when nothing matching shows up within the ready timeout —
    /// an app that surfaces typed text differently is not a failure of
    /// the cold-start measurement itself.
    private func probeEcho(app: XCUIApplication, ready: XCUIElement, config: BenchConfig, start: Date) -> Double? {
        if ready.isHittable { ready.tap() }
        app.typeText(config.probeChar)
        let echoed = app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", config.probeChar)).firstMatch
        guard echoed.waitForExistence(timeout: min(config.readyTimeoutS, 10)) else { return nil }
        return Date().timeIntervalSince(start) * 1000
    }
}
