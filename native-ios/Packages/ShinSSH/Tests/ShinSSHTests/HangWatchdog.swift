import Darwin
import Foundation
import XCTest

/// Base class of every ShinSSH suite: installs `HangWatchdog` once per run.
class ShinSSHTestCase: XCTestCase {
    override class func setUp() {
        super.setUp()
        HangWatchdog.install()
    }
}

/// FU-SSHHANG: a hung test run must name its test instead of dying silently
/// at check.sh's `timeout`. Makes stdout line-buffered (piped XCTest output
/// is otherwise flushed in 4 KiB blocks, so a killed run loses its last
/// lines) and ends the process with a report when one test, or the gap
/// between two tests, exceeds `SHINSSH_TEST_HANG_SECONDS` (default 240).
final class HangWatchdog: NSObject, XCTestObservation, @unchecked Sendable {
    private static let shared = HangWatchdog()
    private static let installed: Void = {
        fflush(stdout)
        setvbuf(stdout, nil, _IOLBF, 0)
        XCTestObservationCenter.shared.addTestObserver(shared)
        shared.start()
    }()

    static func install() { _ = installed }

    private let lock = NSLock()
    private var current: String?
    private var last = "(before the first test)"
    private var since = Date()
    private var timer: DispatchSourceTimer?
    let limit: TimeInterval = ProcessInfo.processInfo.environment["SHINSSH_TEST_HANG_SECONDS"]
        .flatMap(TimeInterval.init) ?? 240

    func testCaseWillStart(_ testCase: XCTestCase) {
        lock.withLock { current = testCase.name; since = Date() }
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        lock.withLock { current = nil; last = testCase.name; since = Date() }
    }

    func testBundleDidFinish(_ testBundle: Bundle) {
        timer?.cancel()
    }

    private func start() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "shinssh.hang-watchdog"))
        t.schedule(deadline: .now() + 1, repeating: 1)
        t.setEventHandler { [weak self] in self?.check() }
        t.resume()
        timer = t
    }

    private func check() {
        let (what, elapsed) = lock.withLock { () -> (String, TimeInterval) in
            (current.map { "in \($0)" } ?? "after \(last)", Date().timeIntervalSince(since))
        }
        guard elapsed > limit else { return }
        let children = Self.childProcesses()
        let report = "SHINSSH-HANG: no progress for \(Int(elapsed)) s \(what) (limit \(Int(limit)) s)\n"
            + "children of pid \(getpid()) (killed):\n"
            + (children.isEmpty ? "  (none)\n" : children.map { "  \($0.line)\n" }.joined())
        for child in children { kill(child.pid, SIGKILL) }
        fflush(stdout)
        FileHandle.standardError.write(Data(report.utf8))
        print(report)
        fflush(stdout)
        _exit(70)
    }

    /// The processes this test run started (a stuck ssh-keygen, go build or
    /// test sshd shows up here).
    private static func childProcesses() -> [(pid: pid_t, line: String)] {
        #if os(macOS)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-ax", "-o", "pid=,ppid=,stat=,etime=,command="]
        let out = Pipe()
        p.standardOutput = out
        guard (try? p.run()) != nil else { return [] }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let me = getpid()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").compactMap { line in
            let f = line.split(separator: " ", omittingEmptySubsequences: true)
            guard f.count > 1, Int32(f[1]) == me, let pid = Int32(f[0]), pid != p.processIdentifier else { return nil }
            return (pid, line.trimmingCharacters(in: .whitespaces))
        }
        #else
        return []
        #endif
    }
}
