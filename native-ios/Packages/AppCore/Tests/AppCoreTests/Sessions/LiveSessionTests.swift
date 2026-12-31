@testable import AppCore
import Foundation
import Sessions
import ShinKitTesting
import XCTest

final class LiveSessionTests: XCTestCase {
    private func make(
        _ clock: ManualClock = ManualClock(), limit: Int = 512 * 1024, ends: Log<LinkEnd> = Log()
    ) -> LiveSession {
        LiveSession(id: "s1", clock: clock, policy: SessionPolicy(backgroundBufferLimit: limit)) { end in ends.add(end) }
    }

    private func attached(_ session: LiveSession, _ source: FakeSource) async {
        let attempt = await session.beginAttempt()
        let installed = await session.attach(source.bundle(), attempt: attempt)
        XCTAssertTrue(installed)
    }

    func testOutputReachesTheConsumerInOrder() async {
        let session = make(), source = FakeSource(), reader = OutputReader()
        await attached(session, source)
        await reader.read(session)
        for chunk in ["a", "b", "c"] { source.emit(chunk) }
        await eventually("three chunks") { reader.values.count == 3 }
        XCTAssertEqual(reader.text, "abc")
        XCTAssertEqual(source.startCount, 1)
    }

    func testOutputBeforeTheFirstReadIsKept() async {
        let session = make(), source = FakeSource(), reader = OutputReader()
        await attached(session, source)
        source.emit("early ")
        await eventually("held") { await session.heldBeforeFirstRead == 6 }
        await reader.read(session)
        source.emit("late")
        await eventually("both") { reader.text == "early late" }
    }

    func testARexBlockGetsNoSecondAnswerToTerminalQueries() async {
        let session = make(), source = FakeSource(answersTerminalQueries: true, ownsScreen: true)
        await attached(session, source)
        await session.sendReply(Data("\u{1b}[1;1R".utf8))
        await session.sendReply(Data("\u{1b}[?62;c".utf8))
        await session.send("Write-Host X")
        await session.sendControl(Data("\u{1b}[<0;1;1M".utf8))
        await session.flushInput()
        XCTAssertEqual(source.sent.joined(), "Write-Host X\u{1b}[<0;1;1M")
        let owns = await session.remoteOwnsScreen
        XCTAssertTrue(owns)
    }

    func testATmuxSessionStillAnswersTerminalQueries() async {
        let session = make(), source = FakeSource()
        await attached(session, source)
        await session.sendReply(Data("\u{1b}[1;1R".utf8))
        await session.flushInput()
        XCTAssertEqual(source.sent.joined(), "\u{1b}[1;1R")
        let owns = await session.remoteOwnsScreen
        XCTAssertFalse(owns)
    }

    func testSessionQueriesBypassHumanInputTransformsBeforeAndAfterAdoption() async {
        let session = make(), first = FakeSource(), transformed = Log<String>()
        let replies = ["\u{1b}[1;1R", "\u{1b}[?62;c", "\u{1b}[0n"]
        func answer() async {
            for reply in replies { await session.sendReply(Data(reply.utf8)) }
            await session.flushInput()
        }
        await attached(session, first)
        await answer()
        XCTAssertEqual(first.sent.count, replies.count)
        await session.setInputTransform { text in
            transformed.add(text)
            return "human:" + text
        }
        await answer()
        XCTAssertEqual(first.sent.count, 2 * replies.count)
        XCTAssertEqual(transformed.values, [])
        await session.send("typed")
        await session.flushInput()
        XCTAssertEqual(first.sent.last, "human:typed")
        XCTAssertEqual(transformed.values, ["typed"])
        await session.sendControl(Data("\u{1b}[<64;1;1M".utf8))
        await session.flushInput()
        XCTAssertEqual(transformed.values, ["typed"])
        XCTAssertEqual(first.sent.last, "\u{1b}[<64;1;1M")
        await session.setInputTransform(nil)
        await answer()
        XCTAssertEqual(first.sent.count, 3 * replies.count + 2)
        let second = FakeSource()
        await attached(session, second)
        await answer()
        XCTAssertEqual(second.sent.count, replies.count)
        XCTAssertEqual(first.sent.count, 3 * replies.count + 2)
        XCTAssertEqual(first.stopCount, 1)
    }

    func testALateSourceOfAnOlderAttemptIsNotInstalled() async {
        let session = make(), late = FakeSource(), current = FakeSource()
        let older = await session.beginAttempt()
        let newer = await session.beginAttempt()
        let lateInstalled = await session.attach(late.bundle(), attempt: older)
        let currentInstalled = await session.attach(current.bundle(), attempt: newer)
        XCTAssertFalse(lateInstalled)
        XCTAssertEqual(late.startCount, 0)
        XCTAssertTrue(currentInstalled)
        await session.invalidate()
        let afterInvalidate = await session.attach(FakeSource().bundle(), attempt: newer)
        XCTAssertFalse(afterInvalidate)
        let linked = await session.hasLink
        XCTAssertTrue(linked, "an invalidated attempt does not take the live source away")
    }

    func testBackgroundOutputIsHeldUpToTheLimitThenDeliveredAfterAGap() async {
        let session = make(limit: 8), source = FakeSource(), reader = OutputReader()
        await attached(session, source)
        await reader.read(session)
        source.emit("front")
        await eventually("front") { reader.text == "front" }
        await session.setOutputMode(.keepLatest)
        for chunk in ["aaaa", "bbbb", "cccc"] { source.emit(chunk) }
        await waitUntilHandled(session, held: 8, dropped: 4)
        XCTAssertEqual(reader.text, "front")
        await session.setOutputMode(.live)
        source.emit("!")
        await eventually("drained") { reader.text == "front<gap 4>bbbbcccc!" }
    }

    /// #542: the pump handles a chunk some time after the source emits it. Here `cccc` stands for a chunk that is
    /// still on its way when `aaaa` + `bbbb` already fill the limit. It arrives once the wait has seen a full buffer
    /// and keeps waiting; at the latest it arrives after the switch to live, as the slow pump did under load. A wait
    /// that stops at a full buffer switches to live too early, and `cccc` is then shown live after `aaaabbbb`.
    func testTheBackgroundWaitCoversAChunkStillOnItsWayWhenTheLimitIsReached() async {
        let session = make(limit: 8), source = FakeSource(), reader = OutputReader(), late = Once()
        await attached(session, source)
        await reader.read(session)
        source.emit("front")
        await eventually("front") { reader.text == "front" }
        await session.setOutputMode(.keepLatest)
        for chunk in ["aaaa", "bbbb"] { source.emit(chunk) }
        await waitUntilHandled(session, held: 8, dropped: 4) {
            if await session.heldInBackground == 8 { late.run { source.emit("cccc") } }
        }
        XCTAssertEqual(reader.text, "front")
        await session.setOutputMode(.live)
        late.run { source.emit("cccc") }
        source.emit("!")
        await eventually("drained") { reader.text.hasSuffix("!") }
        XCTAssertEqual(reader.text, "front<gap 4>bbbbcccc!")
    }

    /// Waits until the background buffer shows every chunk emitted so far: held and dropped bytes both match. Held
    /// bytes alone are not enough, since the buffer is already full before the last chunk is handled (#542).
    /// `whileWaiting` runs after each poll that is not done yet.
    private func waitUntilHandled(
        _ session: LiveSession, held: Int, dropped: Int, file: StaticString = #filePath, line: UInt = #line,
        whileWaiting: @escaping @Sendable () async -> Void = {}
    ) async {
        await eventually("held \(held), dropped \(dropped)", file: file, line: line) {
            let counts = await (session.heldInBackground, session.droppedInBackground)
            let done = counts == (held, dropped)
            if !done { await whileWaiting() }
            return done
        }
    }

    func testDiscardModeDropsOutputAndPausedModeHoldsIt() async {
        let session = make(), source = FakeSource(), reader = OutputReader()
        await attached(session, source)
        await reader.read(session)
        await session.setOutputMode(.paused)
        source.emit("held")
        await eventually("held") { await session.heldInBackground == 4 }
        await session.setOutputMode(.discard)
        source.emit("dropped")
        source.emit("x")
        await eventually("discarded") { await session.discardedBytes == 8 }
        await session.setOutputMode(.live)
        source.emit("shown")
        await eventually("shown") { reader.text.hasSuffix("shown") }
        XCTAssertEqual(reader.text, "shown")
    }

    func testASourceThatEndsTellsTheOwnerOnceAndInputStops() async {
        let ends = Log<LinkEnd>()
        let session = make(ends: ends), source = FakeSource()
        await attached(session, source)
        source.end(.disconnected)
        await eventually("ended") { ends.values == [.closed] }
        await session.send("after\r")
        await session.flushInput()
        XCTAssertEqual(source.sent, [])
        let linked = await session.hasLink
        XCTAssertFalse(linked)
        let detached = FakeSource()
        await attached(session, detached)
        detached.end(.detached)
        await eventually("detached") { ends.values == [.closed, .detached] }
    }

    func testDetachStopsTheSourceAndIsNotReportedAsAnEnd() async {
        let ends = Log<LinkEnd>()
        let session = make(ends: ends), source = FakeSource()
        await attached(session, source)
        await session.send("typed")
        await session.detach()
        XCTAssertEqual(source.stopCount, 1)
        XCTAssertNil(source.onOutput)
        await session.send("after")
        await session.flushInput()
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(ends.values, [])
        XCTAssertFalse(source.sent.contains("after"))
    }

    func testResizeIsForwardedAndRememberedForTheNextSource() async {
        let session = make(), first = FakeSource(), second = FakeSource()
        await attached(session, first)
        await session.resize(columns: 100, rows: 40)
        await session.detach()
        await session.resize(columns: 120, rows: 50)
        XCTAssertEqual(first.sizes, [TerminalSize(columns: 100, rows: 40)])
        let size = await session.size
        XCTAssertEqual(size, TerminalSize(columns: 120, rows: 50))
        await attached(session, second)
        // #944: the next source is handed the grid at once; an hc attach opens only at its first resize, and the
        // TF-239 grid latch sends no new one after a reconnect.
        XCTAssertEqual(second.sizes, [TerminalSize(columns: 120, rows: 50)])
        await session.resize(columns: 90, rows: 30)
        XCTAssertEqual(second.sizes, [TerminalSize(columns: 120, rows: 50), TerminalSize(columns: 90, rows: 30)])
    }

    func testASourceAttachedBeforeAnyGridIsReportedIsNotGivenADefaultSize() async {
        let session = make(), source = FakeSource()
        await attached(session, source)
        XCTAssertEqual(source.sizes, [], "no made-up 80 x 24 before the view reports its grid (SP-15)")
    }

    func testOutputKeepsItsOrderWhileInputAndModeChangesArriveFromOtherTasks() async {
        let session = make(), source = FakeSource(), reader = OutputReader()
        await attached(session, source)
        await reader.read(session)
        let count = 2000
        let producer = Task.detached { for index in 0..<count { source.emit("\(index),") } }
        let typist = Task.detached { for index in 0..<200 { await session.send("k\(index)\r") } }
        let switcher = Task.detached {
            for _ in 0..<50 {
                await session.setOutputMode(.paused)
                await session.setOutputMode(.live)
            }
        }
        await producer.value
        await typist.value
        await switcher.value
        await session.flushInput()
        let expected = (0..<count).map { "\($0)," }.joined()
        await eventually("all output") { reader.text.count == expected.count }
        XCTAssertEqual(reader.text, expected)
        XCTAssertEqual(source.sent.joined(), (0..<200).map { "k\($0)\r" }.joined())
    }

    func testTheOutputRelayIsSafeFromTwoTasks() async {
        let relay = OutputRelay(limit: 1 << 20)
        let stream = relay.claim()
        let first = Task.detached { for _ in 0..<1000 { relay.emit(.bytes(Data([1]))) } }
        let second = Task.detached { for _ in 0..<1000 { relay.emit(.bytes(Data([2]))) } }
        await first.value
        await second.value
        relay.finish()
        var seen = 0
        for await _ in stream { seen += 1 }
        XCTAssertEqual(seen, 2000)
    }
}
