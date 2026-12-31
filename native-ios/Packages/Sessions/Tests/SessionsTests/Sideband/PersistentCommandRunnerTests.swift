import XCTest
import os
@testable import Sessions

final class PersistentCommandRunnerTests: XCTestCase {
    private struct Boom: Error {}

    func testTwentyConsecutiveCommandsShareOneOpen() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        for _ in 0..<20 {
            let result = try await runner.run("OK")
            XCTAssertEqual(result.output, "ok")
            XCTAssertEqual(result.status, 0)
        }
        XCTAssertEqual(factory.opens, 1)
        await runner.close()
    }

    func testDefaultTimeoutIsEightSeconds() async {
        let runner = PersistentCommandRunner(open: { FakeShellChannel() })
        XCTAssertEqual(runner.defaultTimeout, 8.0)
        await runner.close()
    }

    /// Port: expired marker waiters must not follow subsequent SSH sessions.
    func testExpiredWaiterDoesNotFollowSubsequentSessions() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 0.12)
        try await assertOK(runner, "OK")
        for _ in 0..<3 {
            await assertThrows(Task { try await runner.run("HANG") }, SidebandError.timeout)
            try await assertOK(runner, "OK")
        }
        XCTAssertTrue(factory.channels.first?.closed == true)
        await runner.close()
    }

    func testOutputContainingPreviousMarkerDoesNotEndCommand() async throws {
        let factory = FakeShellFactory()
        let counter = OSAllocatedUnfairLock(initialState: 0)
        let runner = factory.makeRunner(tokenGenerator: {
            counter.withLock { n in
                n += 1
                return "TOKEN\(n)"
            }
        })
        try await assertOK(runner, "OK")
        let forged = try await runner.run("FORGE_PREV")
        XCTAssertTrue(forged.output.contains("TOKEN1:0"), forged.output)
        XCTAssertTrue(forged.output.hasSuffix("ok"), forged.output)
        await runner.close()
    }

    func testOutputContainingFakeInlineMarkerDoesNotEndCommand() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(tokenGenerator: { "SECRETTOKEN" })
        let result = try await runner.run("FORGE_INLINE")
        XCTAssertTrue(result.output.contains("tail"), result.output)
        XCTAssertTrue(result.output.hasSuffix("ok"), result.output)
        await runner.close()
    }

    func testMarkerParseRequiresWholeLine() {
        let token = "TOK"
        let inline = Data("x\u{1e}TOK:0\u{1f}\n".utf8)
        XCTAssertNil(SidebandMarker.parse(bytes: [UInt8](inline), token: token, from: 0))
        let other = Data("\n\u{1e}OTHER:0\u{1f}\n".utf8)
        XCTAssertNil(SidebandMarker.parse(bytes: [UInt8](other), token: token, from: 0))
        let bare = Data("\nTOK:0\n".utf8)
        XCTAssertNil(SidebandMarker.parse(bytes: [UInt8](bare), token: token, from: 0))
        let good = Data("out\n\u{1e}TOK:7\u{1f}\nrest".utf8)
        let parsed = SidebandMarker.parse(bytes: [UInt8](good), token: token, from: 0)
        XCTAssertEqual(parsed?.status, 7)
        XCTAssertEqual(parsed?.lineStart, 4)
    }

    func testTimeoutIsTypedAndNextCommandReopens() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 0.12)
        await assertThrows(Task { try await runner.run("HANG") }, SidebandError.timeout)
        XCTAssertEqual(factory.opens, 1)
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2)
        await runner.close()
    }

    /// Port: idle EOF reopens the shell before writing another command.
    func testIdleEOFReopensBeforeWriting() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        try await assertOK(runner, "OK")
        factory.channels[0].dieIdle()
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2)
        await runner.close()
    }

    /// Port: EOF during command retires waiter and the next command recovers.
    func testEOFDuringCommandRetiresWaiterAndNextRecovers() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 2)
        let task = Task { try await runner.run("HANG") }
        try await waitUntil { factory.channels.first?.writes.isEmpty == false }
        factory.channels[0].dieIdle()
        await assertThrows(task, SidebandError.channelDied("ended"))
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2)
        await runner.close()
    }

    func testDeathWithFailedReopenIsTypedError() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        try await assertOK(runner, "OK")
        factory.channels[0].dieIdle()
        factory.nextOpenError = Boom()
        do {
            _ = try await runner.run("OK")
            XCTFail("expected openFailed")
        } catch let error as SidebandError {
            guard case .openFailed = error else { return XCTFail("got \(error)") }
        }
        try await assertOK(runner, "OK")
        await runner.close()
    }

    /// Port: close cancels an active wait and rejects queued commands promptly.
    func testCloseCancelsActiveAndRejectsQueued() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 5)
        let active = Task { try await runner.run("HANG") }
        try await waitUntil { factory.channels.first?.writes.isEmpty == false }
        let queued = Task { try await runner.run("OK") }
        try await Task.sleep(nanoseconds: 20_000_000)
        await runner.close()
        await assertThrows(active, SidebandError.closed)
        await assertThrows(queued, SidebandError.closed)
        XCTAssertEqual(factory.channels[0].writes.count, 1)
        await assertThrows(Task { try await runner.run("OK") }, SidebandError.closed)
    }

    /// Port: late shell open is closed and cannot contaminate a new shell.
    func testLateOpenIsClosedAndDoesNotContaminate() async throws {
        let factory = FakeShellFactory()
        factory.gateNextOpen = true
        let runner = factory.makeRunner(defaultTimeout: 0.12)
        await assertThrows(Task { try await runner.run("OK") }, SidebandError.timeout)
        try await assertOK(runner, "OK")
        factory.releaseGate()
        try await Task.sleep(nanoseconds: 30_000_000)
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2)
        await runner.close()
    }

    /// Port: synchronous write failure resets instead of poisoning the runner.
    func testWriteFailureResetsRunner() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        do {
            _ = try await runner.run("WRITE_ERROR")
            XCTFail("expected writeFailed")
        } catch let error as SidebandError {
            guard case .writeFailed = error else { return XCTFail("got \(error)") }
        }
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2)
        await runner.close()
    }

    /// Port: a complete response is accepted when the shell closes after it.
    func testCompleteResponseAcceptedWhenShellClosesAfterIt() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        try await assertOK(runner, "OK_AND_CLOSE")
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2)
        await runner.close()
    }

    func testConcurrentCallersServedInSubmissionOrder() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 5)
        var tasks: [Task<SidebandCommandResult, Error>] = []
        for i in 0..<5 {
            tasks.append(Task { try await runner.run("CMD\(i)") })
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        for (i, task) in tasks.enumerated() {
            let r = try await task.value.output
            XCTAssertEqual(r, "ok", "caller \(i)")
        }
        let order = factory.channels[0].writes.map { write in
            (0..<5).first { write.contains("CMD\($0)") } ?? -1
        }
        XCTAssertEqual(order, [0, 1, 2, 3, 4])
        XCTAssertEqual(factory.opens, 1)
        await runner.close()
    }

    func testCancelBeforeSendLeavesNextCorrect() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 5)
        let hanging = Task { try await runner.run("HANG") }
        try await waitUntil { factory.channels.first?.writes.isEmpty == false }
        let queued = Task { try await runner.run("OK") }
        try await Task.sleep(nanoseconds: 20_000_000)
        queued.cancel()
        await assertCancellation(queued)
        hanging.cancel()
        await assertCancellation(hanging)
        XCTAssertEqual(factory.channels[0].writes.count, 1, "cancelled command must not be sent")
        try await assertOK(runner, "OK")
        await runner.close()
    }

    func testCancelMidCommandLeavesNextCorrect() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 5)
        let task = Task { try await runner.run("HANG") }
        try await waitUntil { factory.channels.first?.writes.isEmpty == false }
        task.cancel()
        await assertCancellation(task)
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 2, "cancelled mid-command channel is retired")
        await runner.close()
    }

    func testQueuedCommandTimesOutWithoutBeingSent() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(defaultTimeout: 5)
        let hanging = Task { try await runner.run("HANG") }
        try await waitUntil { factory.channels.first?.writes.isEmpty == false }
        await assertThrows(Task { try await runner.run("OK", timeout: 0.06) }, SidebandError.timeout)
        XCTAssertEqual(factory.channels[0].writes.count, 1)
        hanging.cancel()
        await assertCancellation(hanging)
        await runner.close()
    }

    func testOutputCapIsTypedAndNextRecovers() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner(maxOutputBytes: 1024)
        do {
            _ = try await runner.run("LARGE")
            XCTFail("expected outputTooLarge")
        } catch let error as SidebandError {
            XCTAssertEqual(error, .outputTooLarge(limit: 1024))
        }
        try await assertOK(runner, "OK")
        await runner.close()
    }

    func testExitStatusSurfacedWithOutputAndChannelKept() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        do {
            _ = try await runner.run("STATUS3")
            XCTFail("expected commandFailed")
        } catch let error as SidebandError {
            XCTAssertEqual(error, .commandFailed(status: 3, output: "ok", stderr: ""))
        }
        try await assertOK(runner, "OK")
        XCTAssertEqual(factory.opens, 1)
        await runner.close()
    }

    func testStderrMergedSeparately() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        let result = try await runner.run("STDERR")
        XCTAssertEqual(result.output, "ok")
        XCTAssertEqual(result.stderr, "err!")
        await runner.close()
    }

    func testFreshRandomTokenPerCommand() async throws {
        let factory = FakeShellFactory()
        let runner = factory.makeRunner()
        _ = try await runner.run("OK")
        _ = try await runner.run("OK")
        let writes = factory.channels[0].writes
        let t0 = FakeShellChannel.markerToken(in: writes[0])
        let t1 = FakeShellChannel.markerToken(in: writes[1])
        XCTAssertNotNil(t0)
        XCTAssertNotEqual(t0, t1)
        XCTAssertTrue(writes[0].contains("shinphony_status=$?"))
        await runner.close()
    }

    private func assertOK(_ runner: PersistentCommandRunner, _ command: String) async throws {
        let result = try await runner.run(command)
        XCTAssertEqual(result.output, "ok")
    }

    private func assertThrows<T>(_ task: Task<T, Error>, _ expected: SidebandError) async {
        do {
            _ = try await task.value
            XCTFail("expected \(expected)")
        } catch let error as SidebandError {
            XCTAssertEqual(error, expected)
        } catch {
            XCTFail("expected \(expected), got \(error)")
        }
    }


    private func assertCancellation<T>(_ task: Task<T, Error>) async {
        do {
            _ = try await task.value
            XCTFail("expected CancellationError")
        } catch is CancellationError {
        } catch {
            XCTFail("expected CancellationError, got \(error)")
        }
    }


    private func waitUntil(_ condition: @Sendable () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(nanoseconds: 5_000_000)
        }
        XCTFail("condition never became true")
    }
}
