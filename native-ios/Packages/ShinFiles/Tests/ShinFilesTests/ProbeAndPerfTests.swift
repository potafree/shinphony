import Foundation
import XCTest
@testable import ShinFiles

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    try XCTSkipUnless(env["SHINPHONY_PERF_BUDGET"] == "1" && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

final class ProbeOptionTests: XCTestCase {
    func testBuildsRemotePathOptionsFromProbeOutput() {
        let output = """
        __SHINTERM_TMUXDIR__
        /srv/tmux
        __SHINTERM_PWD__
        /srv/current
        __SHINTERM_HOME__
        /home/me
        """
        let options = RemotePathProbe.options(from: output, workspacePath: "/srv/current/", terminalDirectory: "/srv/terminal/")
        XCTAssertEqual(options.map(\.label), ["tmux", "Terminal", "Current", "Home", "Root"])
        XCTAssertEqual(options.map(\.path), ["/srv/tmux", "/srv/terminal", "/srv/current", "/home/me", "/"])
    }

    func testBuildsWindowsRemotePathProbeFallbackCommand() {
        XCTAssertTrue(RemotePathProbe.posixProbeCommand.contains("__SHINTERM_PWD__"))
        XCTAssertTrue(RemotePathProbe.windowsProbeCommand.hasPrefix("powershell "))
        let options = RemotePathProbe.options(from: """
        __SHINTERM_TMUXDIR__
        __SHINTERM_PWD__
        C:\\Users\\tester\\repo
        __SHINTERM_HOME__
        C:\\Users\\tester
        __SHINTERM_ROOT__
        C:\\
        """, workspacePath: "C:\\Users\\tester\\repo", terminalDirectory: "C:\\Users\\tester\\terminal")
        XCTAssertEqual(options.map(\.label), ["Terminal", "Current", "Home", "Root"])
        XCTAssertEqual(options.map(\.path), ["C:\\Users\\tester\\terminal", "C:\\Users\\tester\\repo", "C:\\Users\\tester", "C:\\"])
    }

    func testProbeMarkersAndPreferMarkedOutput() {
        XCTAssertTrue(RemotePathProbe.hasProbeMarkers("__SHINTERM_PWD__\r\nC:\\Users\\tester"))
        XCTAssertFalse(RemotePathProbe.hasProbeMarkers("printf not found"))
        XCTAssertEqual(RemotePathProbe.preferMarkedOutput("primary", "__SHINTERM_PWD__\n/srv"), "__SHINTERM_PWD__\n/srv")
        XCTAssertEqual(RemotePathProbe.preferMarkedOutput("__SHINTERM_HOME__\n/home", "fallback"), "__SHINTERM_HOME__\n/home")
    }
}

final class PerfBudgetTests: XCTestCase {
    func testListing5000EntriesParsedAndSortedWithin20ms() async throws {
        try perfBudgetGate()
        let backend = FakeDirectoryBackend()
        backend.canonicalByInput["."] = "/root"
        backend.rawEntries = (0..<5000).map { i in
            RawDirectoryEntry(name: "file\(5000 - i).txt", kind: i % 7 == 0 ? .directory : .file, size: UInt64(i), permissions: 0o100644)
        }
        let lister = DirectoryLister(backend: backend)
        var best = Duration.seconds(60)
        for _ in 0..<3 {
            let start = ContinuousClock.now
            let listing = try await lister.load(".", includeHidden: true)
            XCTAssertEqual(listing.entries.count, 5000)
            best = min(best, ContinuousClock.now - start)
        }
        print("PERF_BUDGET listing5000=\(best.components.seconds).\(best.components.attoseconds / 1_000_000_000_000_000)ms")
        XCTAssertLessThan(best, .milliseconds(20))
    }

    func testPathNormalizeWithin2MicrosPerCall() throws {
        try perfBudgetGate()
        let path = "/srv/somewhat/deep/path/to/a/file.txt/"
        var sink = 0
        let calls = 200_000
        let start = ContinuousClock.now
        for _ in 0..<calls { sink += RemotePath.normalize(path).count }
        let elapsed = ContinuousClock.now - start
        let perCallMicros = Double(elapsed.components.seconds * 1_000_000 + elapsed.components.attoseconds / 1_000_000_000_000) / Double(calls)
        print("PERF_BUDGET normalizePerCallMicros=\(perCallMicros) sink=\(sink)")
        XCTAssertLessThan(perCallMicros, 2.0)
    }
}
