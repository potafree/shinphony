import Foundation
import XCTest
@testable import ShinTrace

final class TraceExportTests: XCTestCase {
    private func sampleTrace() -> (TapTrace, () -> Void) {
        let clock = makeClock(Date(timeIntervalSince1970: 1_764_000_000))
        let trace = TapTrace(clock: clock.now)
        trace.record(.tapRow, event: traceEvent)
        clock.advance(3_600)
        trace.record(.tapNotification, event: traceEvent)
        trace.record(.shownTabFocused, event: traceEvent)
        return (trace, { clock.advance(0) })
    }

    func testWindowCountsSteps() {
        let (trace, _) = sampleTrace()
        let recent = TapTraceWindow.recent.records(in: trace)
        XCTAssertEqual(recent.count, 2)
        XCTAssertEqual(TraceExportSummary(records: recent).taps, 1)
        XCTAssertEqual(TraceExportSummary(records: recent).steps, 2)
        XCTAssertEqual(TraceExportSummary.text(recent), "1 tap · 2 steps")
        let all = TapTraceWindow.all.records(in: trace)
        XCTAssertEqual(TraceExportSummary.text(all), "2 taps · 3 steps")
    }

    func testSaveWritesTraceV1BundleOfWindow() throws {
        let (trace, _) = sampleTrace()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("nr43-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let name = try TraceExporter.save(trace: trace, window: .recent, to: url)
        XCTAssertEqual(name, tapTraceFileName(at: trace.now()) + ".json")
        let bundle = try TraceBundle.parse(Data(contentsOf: url))
        XCTAssertEqual(bundle.version, 1)
        XCTAssertEqual(bundle.name, tapTraceFileName(at: trace.now()))
        XCTAssertEqual(bundle.app.compactMap { $0.reason?.rawValue }, ["tap.notification", "shown.tab_focused"])
    }

    func testCopyTextAndEmptyWindowCannotExport() throws {
        let (trace, _) = sampleTrace()
        let text = try TraceExporter.text(trace: trace, window: .recent)
        let bundle = try TraceBundle.parse(Data(text.utf8))
        XCTAssertEqual(bundle.app.count, 2)
        let empty = TapTrace(clock: { Date(timeIntervalSince1970: 1_764_000_000) })
        XCTAssertThrowsError(try TraceExporter.text(trace: empty, window: .all))
        XCTAssertEqual(TraceExportSummary.text([]), "Nothing recorded in this window.")
    }

    func testFileNameShape() {
        let date = Date(timeIntervalSince1970: 1_764_000_000)
        XCTAssertEqual(tapTraceFileName(at: date), "tap-trace-20251124-1600")
    }
}
