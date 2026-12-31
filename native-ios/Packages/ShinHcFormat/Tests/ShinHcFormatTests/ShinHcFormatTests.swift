import CHcMessage
import Foundation
import ShinHcFormat
import XCTest

private func perfBudgetGate() throws {
    try XCTSkipUnless(ProcessInfo.processInfo.environment["SHINPHONY_PERF_BUDGET"] == "1"
                      && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
                      "Wall-clock budget, serial release run (M114)")
}

final class ShinHcFormatTests: XCTestCase {
    func testSharedVectors() throws {
        let path = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("testdata/vectors.json")
        let vectors = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [[Any]])
        for vector in vectors {
            let name = try XCTUnwrap(vector[0] as? String)
            let text = try XCTUnwrap(vector[1] as? String)
            let options = HcFormatOptions(rawValue: try XCTUnwrap(vector[2] as? UInt32))
            let value = HcMessageFormatter.summarize(text, options: options)
            XCTAssertEqual(value.isHc, vector[3] as? Int == 1, name)
            XCTAssertEqual(value.sender, vector[4] as? String, name)
            XCTAssertEqual(value.body, vector[5] as? String, name)
            XCTAssertEqual(value.reach, vector[6] as? String, name)
            XCTAssertEqual(value.isTruncated, vector[7] as? Int == 1, name)
        }
        print("Shared vectors: \(vectors.count)")
    }

    func testDocumentPreservesOriginalAndOuterSpans() {
        let input = "前<hc from='t7 review'>A<hc>B</hc></hc>🙂<hc/>尾"
        let segments = HcMessageFormatter.parseDocument(input)
        XCTAssertEqual(segments.count, 5)
        guard segments.count == 5 else { return }
        XCTAssertEqual(segments[0], .plain("前"))
        guard case .hcMessage(let message) = segments[1] else { return XCTFail("Missing message") }
        XCTAssertEqual(message.raw, "<hc from='t7 review'>A<hc>B</hc></hc>")
        XCTAssertEqual(message.body, "A<hc>B</hc>")
        XCTAssertEqual(message.sender, "review (t7)")
        XCTAssertEqual(segments[2], .plain("🙂"))
        guard case .hcMessage(let empty) = segments[3] else { return XCTFail("Missing empty message") }
        XCTAssertEqual(empty.raw, "<hc/>")
        XCTAssertEqual(segments[4], .plain("尾"))
        XCTAssertEqual(HcMessageFormatter.parseDocument(input, maxSegments: 4), [.plain(input)])
        XCTAssertEqual(HcMessageFormatter.parseDocument(input, maxBytes: 8), [.plain(input)])
        let truncated = "<hc>unclosed"
        XCTAssertEqual(HcMessageFormatter.parseDocument(truncated, options: [.allowTruncated]), [.plain(truncated)])
    }

    func testScalarSafeCapacitiesAndControls() {
        let source = "<hc>A中🙂B&#0;\u{0000}\u{202e}&#x2069;\u{0081}</hc>"
        let expected = ["", "A", "A", "A", "A中", "A中", "A中", "A中", "A中🙂", "A中🙂B"]
        for (capacity, body) in expected.enumerated() {
            let summary = HcMessageFormatter.summarize(source, maxBodyBytes: capacity)
            XCTAssertEqual(summary.body, body, "capacity \(capacity)")
            XCTAssertEqual(summary.isTruncated, capacity < 9)
        }
    }

    func testBoundsAndAtomicRecords() {
        let input = "<hc a='1' b='2'/>"
        input.withCString { pointer in
            var segment = CHcSegment()
            var attr = CHcAttr()
            let stats = chc_parse_document(pointer, input.utf8.count, 0, &segment, 1, &attr, 1)
            XCTAssertEqual(stats.status, CHC_ERR_CAP_EXCEEDED)
            XCTAssertEqual(stats.required_segment_count, 1)
            XCTAssertEqual(stats.required_attr_count, 2)
            XCTAssertEqual(stats.stored_segment_count, 0)
            XCTAssertEqual(stats.stored_attr_count, 0)
        }
        XCTAssertEqual(chc_parse_document(nil, 1, 0, nil, 0, nil, 0).status, CHC_ERR_INVALID_ARG)
        let oversized = String(repeating: "x", count: Int(CHC_MAX_INPUT_BYTES) + 1)
        oversized.withCString { pointer in
            XCTAssertEqual(chc_parse_document(pointer, oversized.utf8.count, 0, nil, 0, nil, 0).status,
                           CHC_ERR_INPUT_TOO_LARGE)
        }
    }

    func testAdversarialCountsAndDepth() {
        let text = String(repeating: "<hc/>", count: 20_480)
        text.withCString { pointer in
            let stats = chc_parse_document(pointer, text.utf8.count, 0, nil, 0, nil, 0)
            XCTAssertEqual(stats.required_segment_count, 20_480)
            XCTAssertEqual(stats.hc_message_count, 20_480)
            XCTAssertEqual(stats.scanned_bytes, 102_400)
            XCTAssertLessThanOrEqual(stats.work_units, 409_600)
        }
        XCTAssertTrue(HcMessageFormatter.summarize(text).isHc)
        XCTAssertEqual(HcMessageFormatter.parseDocument(text), [.plain(text)])
        let deeplyNested = String(repeating: "<hc>", count: 9) + String(repeating: "</hc>", count: 9)
        XCTAssertEqual(HcMessageFormatter.parseDocument(deeplyNested), [.plain(deeplyNested)])
    }

    func testAdversarialReleaseBudget() throws {
        try perfBudgetGate()
        let text = String(repeating: "<hc ", count: 25_600)
        var elapsed = [Double]()
        text.withCString { pointer in
            for _ in 0..<10 {
                let start = DispatchTime.now().uptimeNanoseconds
                let stats = chc_parse_document(pointer, text.utf8.count, 0, nil, 0, nil, 0)
                let end = DispatchTime.now().uptimeNanoseconds
                elapsed.append(Double(end - start) / 1_000_000)
                XCTAssertEqual(stats.scanned_bytes, 102_400)
                XCTAssertLessThanOrEqual(stats.work_units, 409_600)
            }
        }
        let median = elapsed.sorted()[elapsed.count / 2]
        print("100 KiB repeated <hc median ms: \(median), samples: \(elapsed)")
        XCTAssertLessThan(median, 2.0)
    }
}
