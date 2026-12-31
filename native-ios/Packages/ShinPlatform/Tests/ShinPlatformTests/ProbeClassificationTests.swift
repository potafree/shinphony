import XCTest
@testable import ShinPlatform

final class ProbeClassificationTests: XCTestCase {
    private func makeProber(
        signals: [ProbeSignal] = [],
        timeout: Duration = .seconds(3)
    ) -> (LocalNetworkProber, FakeProbeFactory) {
        let factory = FakeProbeFactory(signalsOnStart: signals)
        let prober = LocalNetworkProber(timeout: timeout, sessionFactory: { factory.makeSession() })
        return (prober, factory)
    }

    func testGrantedWhenReadyFollowedByNonEmptyResults() async {
        let (prober, _) = makeProber(signals: [.ready, .resultsFound(count: 1)])
        let result = await prober.probe()
        XCTAssertEqual(result, .granted)
    }

    func testGrantedWhenBrowseFindsResultsAfterWaiting() async {
        let (prober, _) = makeProber(signals: [.waitingOther, .resultsFound(count: 2)])
        let result = await prober.probe()
        XCTAssertEqual(result, .granted)
    }

    func testReadyAloneIsNonDecisiveAndTimesOutUnknown() async {
        let (prober, factory) = makeProber(signals: [.ready], timeout: .milliseconds(80))
        let result = await prober.probe()
        XCTAssertEqual(result, .unknown)
        XCTAssertEqual(factory.sessions.first?.cancelCount, 1)
    }

    func testEmptyResultsKeepWaitingUntilTimeout() async {
        let (prober, _) = makeProber(signals: [.resultsFound(count: 0)], timeout: .milliseconds(80))
        let result = await prober.probe()
        XCTAssertEqual(result, .unknown)
    }

    func testEmptyResultsThenNonEmptyResultsGranted() async {
        let (prober, _) = makeProber(signals: [.ready, .resultsFound(count: 0), .resultsFound(count: 1)])
        let result = await prober.probe()
        XCTAssertEqual(result, .granted)
    }

    func testSignalMappingReadyAndEmptyResultsAreNonDecisive() {
        XCTAssertNil(ProbeSignal.ready.permission)
        XCTAssertNil(ProbeSignal.resultsFound(count: 0).permission)
        XCTAssertNil(ProbeSignal.resultsFound(count: -1).permission)
        XCTAssertEqual(ProbeSignal.resultsFound(count: 3).permission, .granted)
    }

    func testDeniedWhenWaitingWithPolicyDeniedErrorCode() async {
        let (prober, _) = makeProber(signals: [.waiting(errorCode: ProbeSignal.policyDeniedErrorCode)])
        let result = await prober.probe()
        XCTAssertEqual(result, .denied)
    }

    func testDeniedWhenPolicyDeniedArrivesAfterOtherWaiting() async {
        let (prober, _) = makeProber(signals: [.waitingOther, .waitingPolicyDenied])
        let result = await prober.probe()
        XCTAssertEqual(result, .denied)
    }

    func testPolicyDeniedSignalMapsOnlyTheExactDNSCode() {
        XCTAssertEqual(ProbeSignal.policyDeniedErrorCode, -65570)
        XCTAssertEqual(ProbeSignal.waiting(errorCode: -65570), .waitingPolicyDenied)
        XCTAssertEqual(ProbeSignal.waiting(errorCode: -65555), .waitingOther)
        XCTAssertEqual(ProbeSignal.waiting(errorCode: 0), .waitingOther)
    }

    func testUnknownWhenNothingArrivesWithinTimeout() async {
        let (prober, _) = makeProber(timeout: .milliseconds(80))
        let result = await prober.probe()
        XCTAssertEqual(result, .unknown)
    }

    func testUnknownWhenOnlyOtherWaitingArrivesBeforeTimeout() async {
        let (prober, _) = makeProber(signals: [.waitingOther], timeout: .milliseconds(80))
        let result = await prober.probe()
        XCTAssertEqual(result, .unknown)
    }

    func testUnknownWhenBrowserFails() async {
        let (prober, _) = makeProber(signals: [.failed])
        let result = await prober.probe()
        XCTAssertEqual(result, .unknown)
    }

    func testFirstDecisiveSignalWinsGrantedThenDenied() async {
        let (prober, _) = makeProber(signals: [.ready, .resultsFound(count: 1), .waitingPolicyDenied])
        let result = await prober.probe()
        XCTAssertEqual(result, .granted)
    }

    func testFirstDecisiveSignalWinsDeniedThenReady() async {
        let (prober, _) = makeProber(signals: [.waitingPolicyDenied, .resultsFound(count: 1)])
        let result = await prober.probe()
        XCTAssertEqual(result, .denied)
    }

    func testCancelReturnsNotDeterminedPromptly() async {
        let (prober, factory) = makeProber(timeout: .seconds(30))
        let task = Task { await prober.probe() }
        try? await Task.sleep(for: .milliseconds(50))
        task.cancel()
        let result = await task.value
        XCTAssertEqual(result, .notDetermined)
        XCTAssertEqual(factory.sessions.first?.cancelCount, 1)
    }

    func testNeverAnsweringFakeFinishesWithinInjectedTimeoutPlusOneSecond() async {
        let (prober, factory) = makeProber(timeout: .milliseconds(200))
        let started = Date()
        let result = await prober.probe()
        let elapsed = Date().timeIntervalSince(started)
        XCTAssertEqual(result, .unknown)
        XCTAssertLessThan(elapsed, 1.2, "elapsed \(elapsed)s")
        XCTAssertEqual(factory.sessions.first?.cancelCount, 1)
    }

    func testBrowserCancelledExactlyOnceInEveryPath() async {
        let ready = makeProber(signals: [.ready, .resultsFound(count: 1)])
        _ = await ready.0.probe()
        XCTAssertEqual(ready.1.sessions.first?.cancelCount, 1, "granted path")

        let denied = makeProber(signals: [.waitingPolicyDenied])
        _ = await denied.0.probe()
        XCTAssertEqual(denied.1.sessions.first?.cancelCount, 1, "denied path")

        let timedOut = makeProber(timeout: .milliseconds(50))
        _ = await timedOut.0.probe()
        XCTAssertEqual(timedOut.1.sessions.first?.cancelCount, 1, "timeout path")

        let failed = makeProber(signals: [.failed])
        _ = await failed.0.probe()
        XCTAssertEqual(failed.1.sessions.first?.cancelCount, 1, "failed path")
    }

    func testBrowserCancelledOnTaskCancellation() async {
        let (prober, factory) = makeProber(timeout: .seconds(30))
        let task = Task { await prober.probe() }
        try? await Task.sleep(for: .milliseconds(30))
        task.cancel()
        _ = await task.value
        XCTAssertEqual(factory.sessions.first?.startCount, 1)
        XCTAssertEqual(factory.sessions.first?.cancelCount, 1)
    }

    func testProbeIfNeededSkipsPublicHostWithoutStartingSession() async {
        let (prober, factory) = makeProber(signals: [.waitingPolicyDenied])
        let result = await prober.probeIfNeeded(host: "203.0.113.10")
        XCTAssertEqual(result, .granted)
        XCTAssertEqual(factory.makeCount, 0)
    }

    func testProbeIfNeededSkipsLoopbackWithoutStartingSession() async {
        let (prober, factory) = makeProber(signals: [.waitingPolicyDenied])
        let result = await prober.probeIfNeeded(host: "127.0.0.1")
        XCTAssertEqual(result, .granted)
        XCTAssertEqual(factory.makeCount, 0)
    }

    func testProbeIfNeededProbesLocalHost() async {
        let (prober, factory) = makeProber(signals: [.waitingPolicyDenied])
        let result = await prober.probeIfNeeded(host: "192.168.200.1")
        XCTAssertEqual(result, .denied)
        XCTAssertEqual(factory.makeCount, 1)
        XCTAssertEqual(factory.sessions.first?.startCount, 1)
    }

    func testProbeIfNeededProbesBareHostname() async {
        let (prober, factory) = makeProber(signals: [.ready, .resultsFound(count: 1)])
        let result = await prober.probeIfNeeded(host: "nas")
        XCTAssertEqual(result, .granted)
        XCTAssertEqual(factory.makeCount, 1)
    }

    func testDeniedSettingsExplanationOnlyForDeniedAndNamesSettingsPath() {
        let explanation = LocalNetworkPermission.denied.deniedSettingsExplanation
        XCTAssertNotNil(explanation)
        XCTAssertTrue(explanation?.contains("Settings") ?? false, String(describing: explanation))
        XCTAssertTrue(explanation?.contains("Local Network") ?? false, String(describing: explanation))
        XCTAssertNil(LocalNetworkPermission.granted.deniedSettingsExplanation)
        XCTAssertNil(LocalNetworkPermission.unknown.deniedSettingsExplanation)
        XCTAssertNil(LocalNetworkPermission.notDetermined.deniedSettingsExplanation)
    }
}
