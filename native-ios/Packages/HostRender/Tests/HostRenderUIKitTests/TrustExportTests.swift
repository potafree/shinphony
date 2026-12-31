#if canImport(UIKit)
import HostRender
import UIKit
import XCTest

@MainActor
final class TrustExportTests: XCTestCase {
    func testTrustSetCoversThreeViewsWithBaselinesAndControlFrames() throws {
        let snapshots = try HostRender.trustSet()
        XCTAssertEqual(snapshots.count, HostRender.ReferenceView.allCases.count * HostRender.trustVariants.count)
        for snapshot in snapshots {
            XCTAssertGreaterThan(snapshot.png.count, 1000, snapshot.name)
            switch snapshot.view {
            case .textRoles:
                XCTAssertEqual(snapshot.geometry.filter { $0.key.hasPrefix("text.") && $0.value.baseline != nil }.count, 11, snapshot.name)
            case .controls:
                for id in ["control.switch", "control.filledButton", "control.systemButton"] {
                    XCTAssertNotNil(snapshot.geometry[id], "\(snapshot.name) \(id)")
                }
            case .groupedList:
                XCTAssertGreaterThanOrEqual(snapshot.geometry.filter { $0.key.hasPrefix("list.row.") }.count, 6, snapshot.name)
            }
        }
        if let directory = HostRender.outputDirectory?.appendingPathComponent(HostRender.platformName) {
            for snapshot in snapshots { try snapshot.write(to: directory) }
        }
    }
}
#endif
