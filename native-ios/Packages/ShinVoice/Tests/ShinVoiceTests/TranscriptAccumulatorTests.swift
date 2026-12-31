import XCTest
@testable import ShinVoice

/// #740: the Apple recogniser's callbacks folded into one transcript. On-device recognition ends a segment at a
/// pause and then reports only the new segment; replacing the text on every callback kept the last segment only.
final class TranscriptAccumulatorTests: ShinVoiceTestCase {
    private func fold(_ steps: [(String, Bool)]) -> TranscriptAccumulator {
        var transcript = TranscriptAccumulator()
        for (text, ended) in steps { transcript.add(text, segmentEnded: ended) }
        return transcript
    }

    func testSegmentResetKeepsEarlierSegments() {
        let transcript = fold([("hello", false), ("hello world", false), ("hello world", true),
                               ("how", false), ("how are you", false)])
        XCTAssertEqual(transcript.text, "hello world how are you")
        XCTAssertEqual(transcript.segmentCount, 2)
        XCTAssertEqual(transcript.resets, 0)
    }

    func testResetWithoutMetadataIsDetected() {
        let transcript = fold([("open the settings file and", false), ("open the settings file and change the port", false),
                               ("then", false), ("then run the tests", false)])
        XCTAssertEqual(transcript.text, "open the settings file and change the port then run the tests")
        XCTAssertEqual(transcript.resets, 1)
    }

    func testCumulativeRecogniserIsNotDuplicated() {
        let transcript = fold([("hello world", false), ("hello world", true),
                               ("Hello world. How", false), ("Hello world. How are you", false), ("Hello world. How are you", true),
                               ("Hello world. How are you? Fine", false)])
        XCTAssertEqual(transcript.text, "Hello world. How are you? Fine")
    }

    func testRevisionInsideASegmentReplaces() {
        let transcript = fold([("I scream", false), ("ice cream", false), ("ice cream please", false)])
        XCTAssertEqual(transcript.text, "ice cream please")
        XCTAssertEqual(transcript.segmentCount, 1)
        XCTAssertEqual(transcript.resets, 0)
    }

    /// On a recogniser that resets, a new segment may begin with the words already said; they are kept twice.
    func testRepeatedWordsAfterASegmentEndAreKept() {
        let transcript = fold([("hello world", true), ("hello", false), ("hello world", false), ("hello world again", false)])
        XCTAssertEqual(transcript.text, "hello world hello world again")
    }

    func testChineseSegmentsJoinWithoutSpace() {
        let transcript = fold([("打开设置文件，", true), ("把端口改成八零八零", false)])
        XCTAssertEqual(transcript.text, "打开设置文件，把端口改成八零八零")
    }

    func testMixedLatinAndCJKJoin() {
        XCTAssertEqual(fold([("run the tests", true), ("然后提交", false)]).text, "run the tests然后提交")
        XCTAssertEqual(fold([("然后提交", true), ("and push", false)]).text, "然后提交and push")
        XCTAssertEqual(fold([("first part ", true), ("second part", false)]).text, "first part second part")
        XCTAssertEqual(fold([("first part.", true), ("Second part", false)]).text, "first part. Second part")
    }

    func testEmptyResultsChangeNothing() {
        let transcript = fold([("hello", false), ("", false), ("hello", true), ("", true)])
        XCTAssertEqual(transcript.text, "hello")
        XCTAssertEqual(transcript.segmentCount, 1)
    }

    /// A new recognition task starts from nothing: what the earlier tasks heard is sealed and never compared again.
    func testSealKeepsTheTextAcrossANewTask() {
        var transcript = fold([("one two", true), ("three", false)])
        transcript.seal()
        transcript.add("one", segmentEnded: false)
        transcript.add("one two three four", segmentEnded: false)
        XCTAssertEqual(transcript.text, "one two three one two three four")
    }

    /// 60 s of speech as 12 segments of 25 words, each growing word by word, on a recogniser that resets.
    func testSixtySecondScriptKeepsEveryWord() {
        let words = (1 ... 300).map { "w\($0)" }
        for resets in [true, false] {
            var transcript = TranscriptAccumulator()
            for segment in 0 ..< 12 {
                let start = resets ? segment * 25 : 0
                for end in (segment * 25 + 1) ... (segment * 25 + 25) {
                    transcript.add(words[start ..< end].joined(separator: " "), segmentEnded: end % 25 == 0)
                }
            }
            XCTAssertEqual(transcript.text.split(separator: " ").map(String.init), words, resets ? "resetting" : "cumulative")
        }
    }
}
