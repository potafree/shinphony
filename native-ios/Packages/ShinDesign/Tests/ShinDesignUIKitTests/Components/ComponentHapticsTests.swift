#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ComponentHapticsTests: XCTestCase {
    private let theme = ShinTheme.shinphonyDark

    private final class Host: UIViewController {
        let subject: UIView
        init(_ subject: UIView) { self.subject = subject; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            subject.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subject)
            NSLayoutConstraint.activate([
                subject.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                subject.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                subject.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
            ])
        }
    }

    func testTypingAndScrollingDoNotCallHapticsHelper() {
        let recorder = ShinHapticsRecorder()
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        let field = ShinTextField(theme: theme, label: "Name")
        let controller = Host(field)
        HostRender.host(controller, size: HostRender.Device.iPhone.size)
        field.textField.text = "typed"
        field.textField.sendActions(for: .editingChanged)
        XCTAssertEqual(recorder.selectionCount, 0)

        let scroll = UIScrollView(frame: CGRect(x: 0, y: 0, width: 200, height: 200))
        scroll.contentSize = CGSize(width: 200, height: 800)
        scroll.contentOffset = CGPoint(x: 0, y: 120)
        _ = Host(scroll)
        XCTAssertEqual(recorder.selectionCount, 0)
    }

    func testDiscreteSelectionCallsHapticsHelperOnce() {
        let recorder = ShinHapticsRecorder()
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        var selected: [Int] = []
        let segmented = ShinToolSegmented(
            theme: theme,
            segments: [
                ShinToolSegment(systemImage: "terminal", label: "Terminal"),
                ShinToolSegment(systemImage: "folder", label: "Files"),
            ],
            selectedIndex: 0, onSelect: { selected.append($0) })
        let host = Host(segmented)
        HostRender.host(host, size: HostRender.Device.iPhone.size)
        segmented.segmentControls[0].tapForTesting()
        XCTAssertEqual(recorder.selectionCount, 0)
        XCTAssertTrue(selected.isEmpty)
        segmented.segmentControls[1].tapForTesting()
        XCTAssertEqual(selected, [1])
        XCTAssertEqual(recorder.selectionCount, 1)
    }

    func testHapticsRecorderCountsPrepareSelectionAndStyledImpactsWithIntensity() {
        let recorder = ShinHapticsRecorder()
        var now: TimeInterval = 100.0
        recorder.clock = { now }
        ShinHaptics.sink = recorder
        defer { ShinHaptics.sink = nil }

        ShinHaptics.prepare()
        now = 100.18
        ShinHaptics.impact(.rigid, intensity: 0.65)
        now = 100.24
        ShinHaptics.selection()
        now = 100.32
        ShinHaptics.impact(.soft, intensity: 0.40)
        now = 100.40
        ShinHaptics.impact(.light, intensity: 0.85)

        XCTAssertEqual(recorder.selectionCount, 1)
        XCTAssertEqual(recorder.prepareCount, 1)
        XCTAssertEqual(recorder.events.count, 5)
        XCTAssertEqual(recorder.events[0], ShinHapticEvent(kind: .prepare, intensity: nil, timestamp: 100.0))
        XCTAssertEqual(recorder.events[1], ShinHapticEvent(kind: .impact(.rigid), intensity: 0.65, timestamp: 100.18))
        XCTAssertEqual(recorder.events[2], ShinHapticEvent(kind: .selection, intensity: nil, timestamp: 100.24))
        XCTAssertEqual(recorder.events[3], ShinHapticEvent(kind: .impact(.soft), intensity: 0.40, timestamp: 100.32))
        XCTAssertEqual(recorder.events[4], ShinHapticEvent(kind: .impact(.light), intensity: 0.85, timestamp: 100.40))
        recorder.reset()
        XCTAssertEqual(recorder.selectionCount, 0)
        XCTAssertTrue(recorder.events.isEmpty)
    }

    func testDefaultGeneratorsDoNotCrashHeadless() {
        ShinHaptics.sink = nil
        ShinHaptics.prepare()
        ShinHaptics.selection()
        ShinHaptics.impact(.light, intensity: 0.70)
        ShinHaptics.impact(.medium, intensity: 1.0)
        ShinHaptics.impact(.rigid, intensity: 0.65)
        ShinHaptics.impact(.soft, intensity: 0.40)
    }
}
#endif
