#if canImport(UIKit)
import AppCore
import HostRender
import ImageIO
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class TerminalPageSnapshotTests: XCTestCase {
    private func decodedSize(_ data: Data) throws -> (width: Int, height: Int) {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height)
    }

    func testCaptureSnapshotIsJPEGAtMost640OnAnIPhonePage() throws {
        let page = PageFixtures.host(try PageFixtures.page(device: .iPhone), device: .iPhone)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        PageFixtures.settle(page.view)

        let data = try XCTUnwrap(page.captureSnapshot(maxPixelLongSide: 640))
        XCTAssertEqual(Array(data.prefix(3)), [0xFF, 0xD8, 0xFF], "expected a JPEG stream")
        let size = try decodedSize(data)
        XCTAssertLessThanOrEqual(max(size.width, size.height), 640)
        XCTAssertGreaterThanOrEqual(max(size.width, size.height), 320)
        XCTAssertGreaterThan(size.width, 0)
        XCTAssertGreaterThan(size.height, 0)
    }

    func testCaptureSnapshotRespectsSmallerMaxPixelLongSide() throws {
        let page = PageFixtures.host(try PageFixtures.page(device: .iPhone), device: .iPhone)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        PageFixtures.settle(page.view)

        let data = try XCTUnwrap(page.captureSnapshot(maxPixelLongSide: 200))
        let size = try decodedSize(data)
        XCTAssertLessThanOrEqual(max(size.width, size.height), 200)
    }

    func testCaptureSnapshotReturnsNilWhenThereIsNoContent() throws {
        let unhosted = try PageFixtures.page(device: .iPhone)
        XCTAssertNil(unhosted.captureSnapshot())

        let blank = PageFixtures.host(try PageFixtures.page(device: .iPhone), device: .iPhone)
        XCTAssertNil(blank.captureSnapshot())
    }

    func testPerfCaptureSnapshotOnA120x40GridWithin16ms() throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(
            (env["SHINPHONY_PERF_BUDGET"] == "1" || env["TEST_RUNNER_SHINPHONY_PERF_BUDGET"] == "1")
                && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil,
            "wall-clock budget: set SHINPHONY_PERF_BUDGET=1")
        let page = try PageFixtures.page(device: .iPad)
        HostRender.host(page, size: HostRender.Device.iPad.size, theme: .dark)
        let controller = page.terminalView.controller
        let cell = controller.cellSize
        let insets = controller.contentInsets
        let currentBars = page.view.bounds.height - page.terminalView.bounds.height
        let currentSide = page.view.bounds.width - page.terminalView.bounds.width
        let size = CGSize(
            width: 120 * cell.width + insets.horizontalTotal + currentSide + 0.25,
            height: 40 * cell.height + insets.verticalTotal + currentBars + 0.25)
        HostRender.host(page, size: size, theme: .dark)
        PageFixtures.settle(page.view)
        XCTAssertEqual(page.terminalView.terminal.cols, 120)
        XCTAssertEqual(page.terminalView.terminal.rows, 40)
        page.terminalView.feed(Data(PageFixtures.sampleOutput.utf8))
        PageFixtures.settle(page.view)
        XCTAssertNotNil(page.captureSnapshot())

        var samples: [Double] = []
        for _ in 0 ..< 20 {
            let start = DispatchTime.now().uptimeNanoseconds
            let data = page.captureSnapshot()
            let end = DispatchTime.now().uptimeNanoseconds
            XCTAssertNotNil(data)
            samples.append(Double(end - start) / 1_000_000)
        }
        samples.sort()
        let median = (samples[9] + samples[10]) / 2
        let line = String(format: "PERF_BUDGET name=terminal-capture-120x40 median_ms=%.3f budget_ms=16", median)
        print(line)
        if let report = env["PERF_BUDGET_REPORT"] {
            try? line.write(toFile: report, atomically: true, encoding: .utf8)
        }
        XCTAssertLessThanOrEqual(median, 16)
    }
}
#endif
