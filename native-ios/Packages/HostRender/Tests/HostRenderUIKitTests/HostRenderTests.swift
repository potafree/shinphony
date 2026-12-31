#if canImport(UIKit)
import CryptoKit
import HostRender
import ImageIO
import UIKit
import XCTest

private func perfBudgetGate() throws {
    let env = ProcessInfo.processInfo.environment
    let enabled = env["SHINPHONY_PERF_BUDGET"] == "1" || env["TEST_RUNNER_SHINPHONY_PERF_BUDGET"] == "1"
    try XCTSkipUnless(enabled && dlsym(UnsafeMutableRawPointer(bitPattern: -2), "__tsan_init") == nil, "wall-clock budget: set SHINPHONY_PERF_BUDGET=1; runs serially via checks.d/60-perf-budgets.sh (M114)")
}

@MainActor
final class HostRenderTests: XCTestCase {
    private func sample() -> UIViewController {
        let controller = UIViewController()
        let label = UILabel()
        label.text = "Shinphony"
        label.font = .preferredFont(forTextStyle: .body)
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        label.accessibilityIdentifier = "sample.label"
        controller.view.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 20),
            label.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 60),
        ])
        return controller
    }

    private func pixelSize(_ data: Data) throws -> CGSize {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return CGSize(width: image.width, height: image.height)
    }

    func testRendersIPhoneSizeAtScaleTwo() throws {
        let data = try HostRender.png(of: sample(), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
        XCTAssertEqual(try pixelSize(data), CGSize(width: 786, height: 1704))
    }

    func testRendersIPadSizeAtScaleTwo() throws {
        let data = try HostRender.png(of: sample(), size: HostRender.Device.iPad.size, theme: .light, contentSizeCategory: .large)
        XCTAssertEqual(try pixelSize(data), CGSize(width: 2048, height: 2732))
    }

    func testThreeRendersHaveIdenticalSHA256() throws {
        var digests = Set<String>()
        for _ in 0..<3 {
            let data = try HostRender.png(of: sample(), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
            digests.insert(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined())
        }
        XCTAssertEqual(digests.count, 1)
    }

    func testOneRenderTakesAtMostFiveSeconds() throws {
        try perfBudgetGate()
        let start = Date()
        _ = try HostRender.png(of: HostRender.ReferenceView.groupedList.makeViewController(), size: HostRender.Device.iPad.size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let elapsed = Date().timeIntervalSince(start)
        print("HOSTRENDER_RENDER_SECONDS \(String(format: "%.3f", elapsed))")
        XCTAssertLessThanOrEqual(elapsed, 5)
    }

    func testThemeChangesPixels() throws {
        let dark = try HostRender.png(of: sample(), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
        let light = try HostRender.png(of: sample(), size: HostRender.Device.iPhone.size, theme: .light, contentSizeCategory: .large)
        XCTAssertNotEqual(dark, light)
    }

    func testContentSizeCategoryScalesText() throws {
        let small = HostRender.host(sample(), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
        let large = HostRender.host(sample(), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        let smallHeight = try XCTUnwrap(HostRender.geometry(of: small.view)["sample.label"]).frame.height
        let largeHeight = try XCTUnwrap(HostRender.geometry(of: large.view)["sample.label"]).frame.height
        XCTAssertGreaterThan(largeHeight, smallHeight * 2)
    }

    func testGeometryReportsLabelBaselineInsideFrame() throws {
        let hosted = HostRender.host(sample(), size: HostRender.Device.iPhone.size, theme: .dark, contentSizeCategory: .large)
        let entry = try XCTUnwrap(HostRender.geometry(of: hosted.view)["sample.label"])
        let baseline = try XCTUnwrap(entry.baseline)
        XCTAssertGreaterThan(baseline, entry.frame.minY)
        XCTAssertLessThanOrEqual(baseline, entry.frame.maxY)
        XCTAssertEqual(entry.frame.minX, 20, accuracy: 0.01)
    }
}
#endif
