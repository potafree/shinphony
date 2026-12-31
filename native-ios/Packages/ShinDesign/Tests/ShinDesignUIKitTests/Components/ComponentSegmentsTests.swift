#if canImport(UIKit)
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ComponentSegmentsTests: XCTestCase {
    private let theme = ShinTheme.shinphonyDark

    private func makeSegmented(selectedIndex: Int = 0, _ onSelect: @escaping (Int) -> Void) -> ShinToolSegmented {
        ShinToolSegmented(
            theme: theme,
            segments: [
                ShinToolSegment(systemImage: "checklist", label: "Changes"),
                ShinToolSegment(systemImage: "clock", label: "History"),
            ],
            selectedIndex: selectedIndex,
            onSelect: onSelect)
    }

    func testToolSegmentedSelectsBackToTheInitialSegment() {
        var selected: [Int] = []
        let segmented = makeSegmented { selected.append($0) }

        segmented.segmentControls[1].tapForTesting()
        XCTAssertEqual(selected, [1])
        XCTAssertEqual(segmented.selectedIndex, 1)

        segmented.segmentControls[0].tapForTesting()
        XCTAssertEqual(selected, [1, 0], "tapping the initial segment again must select it")
        XCTAssertEqual(segmented.selectedIndex, 0)
        XCTAssertTrue(segmented.segmentControls[0].itemSelected)
        XCTAssertFalse(segmented.segmentControls[1].itemSelected)
    }

    func testToolSegmentedIgnoresTheAlreadySelectedSegment() {
        var selected: [Int] = []
        let segmented = makeSegmented(selectedIndex: 1) { selected.append($0) }

        segmented.segmentControls[1].tapForTesting()
        XCTAssertEqual(selected, [])
        segmented.segmentControls[0].tapForTesting()
        segmented.segmentControls[0].tapForTesting()
        XCTAssertEqual(selected, [0], "re-tapping the live selection must not fire again")
        XCTAssertEqual(segmented.selectedIndex, 0)
    }

    func testToolSegmentedTracksProgrammaticSelection() {
        var selected: [Int] = []
        let segmented = makeSegmented { selected.append($0) }

        segmented.setSelectedIndex(1)
        segmented.segmentControls[0].tapForTesting()
        XCTAssertEqual(selected, [0])
        XCTAssertEqual(segmented.selectedIndex, 0)
    }
}
#endif
