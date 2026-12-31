import Foundation
@preconcurrency import ShinAuthShared
import XCTest

private final class UncheckedReplyBox: @unchecked Sendable {
    let reply: (Bool, Error?) -> Void
    init(_ reply: @escaping (Bool, Error?) -> Void) { self.reply = reply }
}

private final class BoxedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: T

    init(_ value: T) { stored = value }

    var value: T {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

private final class ManualBiometricContext: HardwareSshBiometricContext, @unchecked Sendable {
    private let lock = NSLock()
    private let autoReply: (Bool, Error?)?
    private var savedReply: ((Bool, Error?) -> Void)?
    private var evaluations = 0
    private var invalidations = 0

    init(autoReply: (Bool, Error?)? = nil) {
        self.autoReply = autoReply
    }

    var evaluateCount: Int { lock.withLock { evaluations } }
    var invalidateCount: Int { lock.withLock { invalidations } }

    func availabilityFailure() -> HardwareSshAuthFailure? { nil }

    func evaluate(_ reply: @escaping (Bool, Error?) -> Void) {
        let immediate: (Bool, Error?)? = lock.withLock {
            evaluations += 1
            savedReply = reply
            return autoReply
        }
        if let immediate {
            let box = UncheckedReplyBox(reply)
            DispatchQueue.global().async { box.reply(immediate.0, immediate.1) }
        }
    }

    func triggerLateReply(_ ok: Bool, _ error: Error? = nil) {
        let reply = lock.withLock { savedReply }
        reply?(ok, error)
    }

    func invalidate() {
        lock.withLock { invalidations += 1 }
    }
}

final class HardwareSshAuthenticationTests: XCTestCase {
    func testHungEvaluateTimesOutClearsPendingAndAllowsSubsequentAuthenticate() {
        let hung = ManualBiometricContext(autoReply: nil)
        let working = ManualBiometricContext(autoReply: (true, nil))
        let contexts = BoxedValue([hung, working])
        let now = BoxedValue<TimeInterval>(100)
        let auth = HardwareSshAuthentication<ManualBiometricContext>(
            state: { .active },
            clock: { now.value },
            foregroundWaitTimeout: 0.2,
            activeWaitTimeout: 0.2,
            evaluationTimeout: 0.05,
            makeContext: {
                var list = contexts.value
                let next = list.removeFirst()
                contexts.value = list
                return next
            }
        )

        let firstExp = expectation(description: "hung evaluate times out")
        let firstFailure = BoxedValue<HardwareSshAuthFailure?>(nil)
        let firstSucceeded = BoxedValue(false)
        auth.authenticate { result in
            switch result {
            case .success: firstSucceeded.value = true
            case let .failure(failure): firstFailure.value = failure
            }
            firstExp.fulfill()
        }
        wait(for: [firstExp], timeout: 2.0)

        XCTAssertFalse(firstSucceeded.value, "expected hung evaluate to time out")
        XCTAssertEqual(firstFailure.value?.code, "foreground_required")
        XCTAssertEqual(firstFailure.value?.reason, "evaluation_timeout")
        XCTAssertEqual(hung.evaluateCount, 1)
        XCTAssertEqual(hung.invalidateCount, 1)

        now.value += 1
        let secondExp = expectation(description: "subsequent authenticate succeeds")
        let secondContext = BoxedValue<ManualBiometricContext?>(nil)
        let secondFailure = BoxedValue<HardwareSshAuthFailure?>(nil)
        auth.authenticate { result in
            switch result {
            case let .success(context): secondContext.value = context
            case let .failure(failure): secondFailure.value = failure
            }
            secondExp.fulfill()
        }
        wait(for: [secondExp], timeout: 2.0)

        XCTAssertNil(secondFailure.value, "subsequent authenticate must not be blocked by biometry_busy")
        XCTAssertTrue(secondContext.value === working)
        XCTAssertEqual(working.evaluateCount, 1)

        // A late OS callback from the hung context must be ignored safely.
        hung.triggerLateReply(true, nil)
        let drainExp = expectation(description: "drain main queue")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { drainExp.fulfill() }
        wait(for: [drainExp], timeout: 1.0)
        XCTAssertTrue(auth.hasOpenWindow)
    }

    func testReplyBeforeEvaluationTimeoutCancelsWatchdog() {
        let appState = BoxedValue<HardwareSshApplicationState>(.active)
        let context = ManualBiometricContext(autoReply: nil)
        let auth = HardwareSshAuthentication<ManualBiometricContext>(
            state: { appState.value },
            clock: { 100 },
            foregroundWaitTimeout: 1.0,
            activeWaitTimeout: 1.0,
            evaluationTimeout: 0.05,
            makeContext: { context }
        )

        let completedExp = expectation(description: "completed on didBecomeActive")
        let delivered = BoxedValue<ManualBiometricContext?>(nil)
        let deliveredFailure = BoxedValue<HardwareSshAuthFailure?>(nil)
        auth.authenticate { result in
            switch result {
            case let .success(ctx): delivered.value = ctx
            case let .failure(failure): deliveredFailure.value = failure
            }
            completedExp.fulfill()
        }

        // Simulate Face ID succeeding while the sheet briefly leaves the app inactive.
        appState.value = .inactive
        context.triggerLateReply(true, nil)

        // Wait past evaluationTimeout: the watchdog must have been cancelled on reply.
        let pastWatchdog = expectation(description: "wait past evaluationTimeout")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) {
            XCTAssertNil(delivered.value, "must still be awaiting active")
            XCTAssertNil(deliveredFailure.value, "evaluationTimeout must not fire after reply entered awaitActive")
            appState.value = .active
            auth.didBecomeActive()
            pastWatchdog.fulfill()
        }
        wait(for: [pastWatchdog, completedExp], timeout: 2.0)

        XCTAssertNil(deliveredFailure.value)
        XCTAssertTrue(delivered.value === context)
    }
}
