import Foundation
import XCTest
@testable import Sessions

/// Replies with output + the framed marker, then runs `afterMarker`
/// synchronously inside `send` (TT-1, #607).
private final class CloseRaceChannel: PersistentShellChannel, @unchecked Sendable {
    private let lock = NSLock()
    private var onData: (@Sendable (Data) -> Void)?
    private var onClose: (@Sendable (SidebandChannelClose) -> Void)?
    private var closed = false
    let afterMarker: @Sendable () -> Void

    init(afterMarker: @escaping @Sendable () -> Void) { self.afterMarker = afterMarker }

    func installHandlers(onData: @escaping @Sendable (Data) -> Void,
                         onStderr: @escaping @Sendable (Data) -> Void,
                         onClose: @escaping @Sendable (SidebandChannelClose) -> Void) {
        lock.withLock {
            self.onData = onData
            self.onClose = onClose
        }
    }

    func send(_ data: Data) throws {
        let command = String(decoding: data, as: UTF8.self)
        guard let token = FakeShellChannel.markerToken(in: command) else { return }
        let handler = lock.withLock { onData }
        handler?(Data("ok\n\u{1e}\(token):0\u{1f}\n".utf8))
        afterMarker()
    }

    func close() {
        let handler: (@Sendable (SidebandChannelClose) -> Void)? = lock.withLock {
            if closed { return nil }
            closed = true
            return onClose
        }
        handler?(.ended)
    }
}

private final class RunnerBox: @unchecked Sendable {
    let lock = NSLock()
    var runner: PersistentCommandRunner?
    var value: PersistentCommandRunner? { lock.withLock { runner } }
}

final class PersistentCommandRunnerCloseRaceTests: XCTestCase {
    /// NI-P0-7: close() lands after the marker was parsed but before the
    /// output is sliced. Before the fix the slice ran over the cleared
    /// buffer and trapped (index out of range). Now: typed `.closed`.
    func testCloseBetweenParsedMarkerAndSliceFailsWithClosed() async throws {
        for _ in 0..<1000 {
            let box = RunnerBox()
            let runner = PersistentCommandRunner(open: {
                CloseRaceChannel(afterMarker: {
                    guard let runner = box.value else { return }
                    let done = DispatchSemaphore(value: 0)
                    Task.detached { await runner.close(); done.signal() }
                    done.wait()
                })
            }, defaultTimeout: 5)
            box.lock.withLock { box.runner = runner }
            do {
                let result = try await runner.run("OK")
                XCTFail("expected .closed, got \(result)")
                return
            } catch let error as SidebandError {
                XCTAssertEqual(error, .closed)
                if error != .closed { return }
            }
        }
    }

    /// Free race: close() from another thread while the marker arrives.
    /// Either the command completed first ("ok") or it failed `.closed`;
    /// never a crash.
    func testCloseRacingParsedMarkerNeverCrashes() async throws {
        var completed = 0
        var closed = 0
        for _ in 0..<1000 {
            let box = RunnerBox()
            let runner = PersistentCommandRunner(open: {
                CloseRaceChannel(afterMarker: {
                    guard let runner = box.value else { return }
                    Task.detached { await runner.close() }
                })
            }, defaultTimeout: 5)
            box.lock.withLock { box.runner = runner }
            do {
                let result = try await runner.run("OK")
                XCTAssertEqual(result.output, "ok")
                completed += 1
            } catch let error as SidebandError {
                XCTAssertEqual(error, .closed)
                closed += 1
            }
            await runner.close()
        }
        XCTAssertEqual(completed + closed, 1000)
    }
}
