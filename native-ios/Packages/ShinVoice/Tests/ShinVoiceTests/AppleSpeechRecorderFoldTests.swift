import XCTest
@testable import ShinVoice

/// #740: what the recorder does with each recognition callback, without the Speech framework.
final class AppleSpeechRecorderFoldTests: ShinVoiceTestCase {
    private func result(_ text: String?, final: Bool = false, ended: Bool = false, error: String? = nil) -> SpeechResult {
        SpeechResult(text: text, isFinal: final, segmentEnded: ended, error: error)
    }

    func testPartialShowsAccumulatedText() {
        var fold = SpeechFold()
        XCTAssertEqual(fold.take(result("hello world", ended: true), recording: true), .none)
        XCTAssertEqual(fold.take(result("how are"), recording: true), .none)
        XCTAssertEqual(fold.text, "hello world how are", "the live text is everything said so far")
    }

    func testFinalAfterStopFinishesWithTheWholeText() {
        var fold = SpeechFold()
        _ = fold.take(result("hello world", ended: true), recording: true)
        _ = fold.take(result("how are"), recording: true)
        XCTAssertEqual(fold.take(result("how are you", final: true), recording: false), .finished)
        XCTAssertEqual(fold.text, "hello world how are you")
        XCTAssertEqual(fold.note, "")
        XCTAssertEqual(fold.restarts, 0)
    }

    func testTaskEndWhileRecordingRestartsAndKeepsText() {
        var fold = SpeechFold()
        _ = fold.take(result("the first minute of speech"), recording: true)
        XCTAssertEqual(fold.take(result("the first minute of speech", final: true), recording: true), .restart)
        XCTAssertEqual(fold.restarts, 1)
        _ = fold.take(result("and"), recording: true)
        _ = fold.take(result("and the second minute"), recording: true)
        XCTAssertEqual(fold.take(result(nil, error: "timeout"), recording: true), .restart)
        XCTAssertEqual(fold.restarts, 2)
        _ = fold.take(result("the end", final: true), recording: false)
        XCTAssertEqual(fold.text, "the first minute of speech and the second minute the end")
        XCTAssertEqual(fold.note, "")
    }

    func testFailedRestartReturnsKeptTextWithNote() {
        var fold = SpeechFold()
        _ = fold.take(result("keep this"), recording: true)
        XCTAssertEqual(fold.take(result(nil, error: "lost"), recording: true), .restart)
        fold.restartFailed()
        XCTAssertTrue(fold.ended)
        XCTAssertEqual(fold.text, "keep this")
        XCTAssertEqual(fold.note, "Recognition stopped early. Check the text.")
        // Late callbacks of a dead task change nothing.
        XCTAssertEqual(fold.take(result("ghost"), recording: true), .none)
        XCTAssertEqual(fold.text, "keep this")
    }

    /// A recogniser that fails at once every time must not be restarted forever.
    func testTasksThatEndWithoutTextStopRestartingAfterThree() {
        var fold = SpeechFold()
        _ = fold.take(result("some words"), recording: true)
        XCTAssertEqual(fold.take(result(nil, error: "e"), recording: true), .restart)
        XCTAssertEqual(fold.take(result(nil, error: "e"), recording: true), .restart)
        XCTAssertEqual(fold.take(result(nil, error: "e"), recording: true), .restart)
        XCTAssertEqual(fold.take(result(nil, error: "e"), recording: true), .finished)
        XCTAssertTrue(fold.ended)
        XCTAssertEqual(fold.text, "some words")
        XCTAssertEqual(fold.note, "Recognition stopped early. Check the text.")
        XCTAssertEqual(fold.error, "e")
    }

    func testAnErrorWithNoTextAtAllKeepsTheErrorForTheCaller() {
        var fold = SpeechFold()
        XCTAssertEqual(fold.take(result(nil, error: "not available"), recording: false), .finished)
        XCTAssertEqual(fold.text, "")
        XCTAssertEqual(fold.error, "not available")
        XCTAssertEqual(fold.note, "")
    }

    func testStatsCountSegmentsResetsAndRestarts() {
        var fold = SpeechFold()
        _ = fold.take(result("one two three four five six", ended: true), recording: true)
        _ = fold.take(result("seven eight nine ten eleven twelve"), recording: true)
        _ = fold.take(result("x"), recording: true)
        _ = fold.take(result("x", final: true), recording: true)
        _ = fold.take(result("y", final: true), recording: false)
        let stats = fold.stats(seconds: 61.4)
        XCTAssertEqual(stats, VoiceRecognitionStats(segments: 4, resets: 1, restarts: 1, characters: fold.text.count, seconds: 61))
    }
}
