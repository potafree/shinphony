import Darwin
import Foundation
import XCTest

/// Per-test watchdog for `ShinVoiceTests`: arms a timer on a dedicated GCD queue
/// (independent of Swift's cooperative pool and the main queue) for each test and
/// aborts fast with exit 124 naming the hung test if it exceeds the limit.
final class ShinVoiceTestWatchdog: NSObject, XCTestObservation, @unchecked Sendable {
    static let defaultTimeoutSeconds: TimeInterval = 20
    static let shared = ShinVoiceTestWatchdog(timeoutSeconds: configuredTimeoutSeconds())

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "net.potafree.shinphony.shinvoice.watchdog", qos: .userInteractive)
    private let timeoutSeconds: TimeInterval
    private let onTimeout: @Sendable (String, TimeInterval) -> Void
    private var installed = false
    private var token: UInt64 = 0
    private var activeTestName: String?
    private var activeTimer: DispatchSourceTimer?

    init(
        timeoutSeconds: TimeInterval = ShinVoiceTestWatchdog.defaultTimeoutSeconds,
        onTimeout: (@Sendable (String, TimeInterval) -> Void)? = nil
    ) {
        self.timeoutSeconds = max(timeoutSeconds, 0.01)
        self.onTimeout = onTimeout ?? Self.failProcess
        super.init()
    }

    static func install() {
        shared.installOnce()
    }

    private func installOnce() {
        lock.lock()
        let shouldInstall = !installed
        installed = true
        lock.unlock()
        guard shouldInstall else { return }
        setvbuf(stdout, nil, _IOLBF, 0)
        XCTestObservationCenter.shared.addTestObserver(self)
    }

    static func configuredTimeoutSeconds() -> TimeInterval {
        guard let raw = ProcessInfo.processInfo.environment["SHINVOICE_TEST_WATCHDOG_SECONDS"],
              let value = TimeInterval(raw),
              value > 0 else {
            return defaultTimeoutSeconds
        }
        return value
    }

    func arm(testName: String) {
        lock.lock()
        if activeTestName == testName, activeTimer != nil {
            lock.unlock()
            return
        }
        token &+= 1
        let expectedToken = token
        activeTimer?.cancel()
        activeTestName = testName
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + timeoutSeconds, leeway: .milliseconds(25))
        let timeout = timeoutSeconds
        let handler = onTimeout
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.fireIfCurrent(token: expectedToken, testName: testName, timeout: timeout, handler: handler)
        }
        activeTimer = timer
        lock.unlock()
        timer.resume()
    }

    func disarm(testName: String) {
        lock.lock()
        guard activeTestName == testName else {
            lock.unlock()
            return
        }
        token &+= 1
        activeTimer?.cancel()
        activeTimer = nil
        activeTestName = nil
        lock.unlock()
    }

    func testCaseWillStart(_ testCase: XCTestCase) {
        arm(testName: testCase.name)
    }

    func testCaseDidFinish(_ testCase: XCTestCase) {
        disarm(testName: testCase.name)
    }

    private func fireIfCurrent(
        token expectedToken: UInt64,
        testName: String,
        timeout: TimeInterval,
        handler: @Sendable (String, TimeInterval) -> Void
    ) {
        lock.lock()
        guard token == expectedToken else {
            lock.unlock()
            return
        }
        activeTimer?.cancel()
        activeTimer = nil
        activeTestName = nil
        lock.unlock()
        handler(testName, timeout)
    }

    private static func failProcess(testName: String, timeout: TimeInterval) {
        let formatted = timeout >= 1 ? String(format: "%.1f", timeout) : String(format: "%.2f", timeout)
        let message = "\n[ShinVoiceTestWatchdog] FAIL: test hung after \(formatted)s: \(testName)\n"
        fflush(stdout)
        message.withCString { ptr in
            _ = Darwin.write(STDERR_FILENO, ptr, strlen(ptr))
        }
        fflush(stderr)
        _exit(124)
    }
}

class ShinVoiceTestCase: XCTestCase {
    override class func setUp() {
        super.setUp()
        ShinVoiceTestWatchdog.install()
    }

    override func setUp() {
        super.setUp()
        ShinVoiceTestWatchdog.install()
        ShinVoiceTestWatchdog.shared.arm(testName: name)
    }

    override func tearDown() {
        ShinVoiceTestWatchdog.shared.disarm(testName: name)
        super.tearDown()
    }
}

final class ShinVoiceTestWatchdogTests: ShinVoiceTestCase {
    func testWatchdogFiresNamingHungTestWhenTestStalls() {
        let fired = expectation(description: "watchdog fired")
        let capturedName = LockedBox<String?>(nil)
        let capturedTimeout = LockedBox<TimeInterval?>(nil)
        let watchdog = ShinVoiceTestWatchdog(timeoutSeconds: 0.08) { name, timeout in
            capturedName.set(name)
            capturedTimeout.set(timeout)
            fired.fulfill()
        }
        watchdog.arm(testName: "-[ShinVoiceTests.SimulatedSuite testStalledOperation]")
        wait(for: [fired], timeout: 2.0)
        XCTAssertEqual(capturedName.get(), "-[ShinVoiceTests.SimulatedSuite testStalledOperation]")
        XCTAssertEqual(capturedTimeout.get(), 0.08)
    }

    func testWatchdogDoesNotFireWhenTestDisarmsInTime() {
        let fired = LockedBox(false)
        let watchdog = ShinVoiceTestWatchdog(timeoutSeconds: 0.1) { _, _ in
            fired.set(true)
        }
        watchdog.arm(testName: "-[ShinVoiceTests.SimulatedSuite testFastOperation]")
        watchdog.disarm(testName: "-[ShinVoiceTests.SimulatedSuite testFastOperation]")
        let waitDone = expectation(description: "past timeout window")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            waitDone.fulfill()
        }
        wait(for: [waitDone], timeout: 2.0)
        XCTAssertFalse(fired.get())
    }

    func testWatchdogReplacesPreviousTimerWhenNextTestArms() {
        let fired = expectation(description: "second test timed out")
        let firedNames = LockedBox<[String]>([])
        let watchdog = ShinVoiceTestWatchdog(timeoutSeconds: 0.08) { name, _ in
            var current = firedNames.get()
            current.append(name)
            firedNames.set(current)
            fired.fulfill()
        }
        watchdog.arm(testName: "-[ShinVoiceTests.SimulatedSuite testFirst]")
        watchdog.arm(testName: "-[ShinVoiceTests.SimulatedSuite testSecond]")
        wait(for: [fired], timeout: 2.0)
        XCTAssertEqual(firedNames.get(), ["-[ShinVoiceTests.SimulatedSuite testSecond]"])
    }
}
