#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ComponentAccessTests: XCTestCase {
    private let theme = ShinTheme.shinphonyDark

    private final class Host: UIViewController {
        let subject: UIView
        init(_ subject: UIView) { self.subject = subject; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = ShinTheme.shinphonyDark.frame.uiColor
            subject.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subject)
            NSLayoutConstraint.activate([
                subject.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                subject.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                subject.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
            ])
        }
    }

    private final class LeadingHost: UIViewController {
        let subject: UIView
        init(_ subject: UIView) { self.subject = subject; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            subject.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subject)
            NSLayoutConstraint.activate([
                subject.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                subject.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
            ])
        }
    }

    private func hostLeadingOnly(_ view: UIView) {
        let controller = LeadingHost(view)
        HostRender.host(controller, size: CGSize(width: 393, height: 852))
    }

    private func host(_ view: UIView, width: CGFloat = 393) -> Host {
        let controller = Host(view)
        HostRender.host(controller, size: CGSize(width: width, height: 852))
        return controller
    }

    private func assertHit44(_ view: UIView, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertGreaterThanOrEqual(view.bounds.width, 44, "\(name) width \(view.bounds.width)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(view.bounds.height, 44, "\(name) height \(view.bounds.height)", file: file, line: line)
    }

    private func assertLabelAndState(_ view: UIView, _ name: String, selected: Bool? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse((view.accessibilityLabel ?? "").isEmpty, "\(name) label", file: file, line: line)
        if let selected {
            XCTAssertEqual(view.accessibilityTraits.contains(.selected), selected, "\(name) selected trait", file: file, line: line)
        }
        if !view.isAccessibilityElement || view.accessibilityTraits.contains(.button) {
            XCTAssertTrue(view.accessibilityTraits.contains(.button) || view.accessibilityTraits.contains(.staticText) || view.accessibilityTraits.contains(.header), "\(name) trait \(view.accessibilityTraits)", file: file, line: line)
        }
    }

    func testPrimaryButtonHitLabelAndDisabledAlpha() {
        let button = ShinPrimaryButton(theme: theme, title: "Continue", onTap: {})
        _ = host(button)
        assertHit44(button, "primary")
        button.isSelected = true
        assertLabelAndState(button, "primary", selected: true)
        XCTAssertEqual(button.accessibilityLabel, "Continue")
        button.isEnabled = false
        XCTAssertEqual(button.alpha, 0.38, accuracy: 0.001)
        XCTAssertTrue(button.accessibilityTraits.contains(.notEnabled))
    }

    func testSecondaryButtonHitLabelAndDisabledAlpha() {
        let button = ShinSecondaryButton(theme: theme, title: "Cancel", onTap: {})
        _ = host(button)
        assertHit44(button, "secondary")
        assertLabelAndState(button, "secondary", selected: false)
        button.isEnabled = false
        XCTAssertEqual(button.alpha, 0.38, accuracy: 0.001)
    }

    func testTextActionHitLabelAndDisabledAlpha() {
        let action = ShinTextAction(theme: theme, title: "Save", confirm: true, onTap: {})
        _ = host(action)
        assertHit44(action, "textAction")
        assertLabelAndState(action, "textAction")
        XCTAssertEqual(action.accessibilityLabel, "Save")
        action.isEnabled = false
        XCTAssertEqual(action.alpha, 0.38, accuracy: 0.001)
    }

    func testIconButtonHitLabelAndDisabledAlpha() {
        let button = ShinIconButton(theme: theme, systemImage: "plus", label: "New session", onTap: {})
        hostLeadingOnly(button)
        assertHit44(button, "iconButton")
        assertEqual44(button)
        assertLabelAndState(button, "iconButton")
        XCTAssertEqual(button.accessibilityLabel, "New session")
        button.isEnabled = false
        XCTAssertEqual(button.alpha, 0.38, accuracy: 0.001)
    }

    private func assertEqual44(_ view: UIView, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(view.bounds.width, 44, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(view.bounds.height, 44, accuracy: 0.5, file: file, line: line)
    }

    func testPillSegmentHitLabelSelectedAndDisabledAlpha() {
        let segment = ShinPillSegment(theme: theme, label: "Password", isSelected: true, onSelect: { _ in })
        _ = host(segment)
        assertHit44(segment, "pillSegment")
        assertLabelAndState(segment, "pillSegment", selected: true)
        segment.setSegmentSelected(false)
        XCTAssertFalse(segment.accessibilityTraits.contains(.selected))
        segment.isEnabled = false
        XCTAssertEqual(segment.alpha, 0.38, accuracy: 0.001)
    }

    func testToolSegmentedHitLabelSelectedAndDisabledAlpha() {
        let segmented = ShinToolSegmented(
            theme: theme,
            segments: [
                ShinToolSegment(systemImage: "terminal", label: "Terminal"),
                ShinToolSegment(systemImage: "folder", label: "Files"),
            ],
            selectedIndex: 1, onSelect: { _ in })
        _ = host(segmented)
        XCTAssertEqual(segmented.segmentControls.count, 2)
        for (index, item) in segmented.segmentControls.enumerated() {
            assertHit44(item, "toolSegment[\(index)]")
            assertLabelAndState(item, "tool[\(index)]", selected: index == 1)
        }
        XCTAssertEqual(segmented.segmentControls[1].accessibilityLabel, "Files")
        segmented.segmentControls[0].isEnabled = false
        XCTAssertEqual(segmented.segmentControls[0].alpha, 0.38, accuracy: 0.001)
    }

    func testTextFieldHitLabelAndDisabledAlpha() {
        let field = ShinTextField(theme: theme, label: "Name", placeholder: "Mac mini")
        _ = host(field)
        assertHit44(field.textField, "textFieldBox")
        XCTAssertEqual(field.textField.accessibilityLabel, "Name")
        XCTAssertFalse(field.labelView.isAccessibilityElement)
        field.setComponentEnabled(false)
        XCTAssertEqual(field.alpha, 0.38, accuracy: 0.001)
        XCTAssertTrue(field.textField.accessibilityTraits.contains(.notEnabled))
    }

    func testTextFieldLabelAboveErrorBelowAndFocusRing() {
        let field = ShinTextField(theme: theme, label: "Port", text: "22", errorText: "Use a port from 1 to 65535")
        _ = host(field)
        XCTAssertLessThanOrEqual(field.labelView.frame.maxY, field.textField.frame.minY)
        XCTAssertEqual(field.textField.frame.minY - field.labelView.frame.maxY, 6, accuracy: 0.5)
        XCTAssertEqual(field.errorLabel?.text, "Use a port from 1 to 65535")
        XCTAssertGreaterThan(field.errorLabel!.frame.minY, field.textField.frame.maxY)
        field.applyFocusRing(focused: true)
        XCTAssertEqual(field.textField.layer.borderWidth, 2, accuracy: 0.001)
        XCTAssertEqual(field.textField.layer.cornerRadius, ShinRadius.control, accuracy: 0.001)
    }

    func testSwitchHitTraitsAccentAndDisabledAlpha() {
        let toggle = ShinSwitch(theme: theme, isOn: true, onChange: { _ in })
        toggle.switchControl.accessibilityLabel = "Notifications"
        _ = host(toggle)
        assertHit44(toggle, "switch")
        assertLabelAndState(toggle.switchControl, "switch")
        XCTAssertTrue(toggle.switchControl.isOn)
        let onColor = requireColor(toggle.switchControl.onTintColor)
        assertColor(onColor, equals: theme.accent)
        toggle.setComponentEnabled(false)
        XCTAssertEqual(toggle.alpha, 0.38, accuracy: 0.001)
    }

    func testSwitchIntrinsicSizeFitsCellAccessoryUse() {
        let toggle = ShinSwitch(theme: theme, isOn: true, onChange: { _ in })
        XCTAssertNotEqual(toggle.intrinsicContentSize.width, UIView.noIntrinsicMetric)
        XCTAssertEqual(toggle.intrinsicContentSize.width, toggle.switchControl.intrinsicContentSize.width, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(toggle.intrinsicContentSize.height, toggle.switchControl.intrinsicContentSize.height)
    }

    private func requireColor(_ color: UIColor?, file: StaticString = #filePath, line: UInt = #line) -> (Double, Double, Double, Double) {
        let color = color ?? .clear
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a), "color components", file: file, line: line)
        return (Double(r), Double(g), Double(b), Double(a))
    }

    private func assertColor(_ actual: (Double, Double, Double, Double), equals expected: ShinColor, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.0, expected.red, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.1, expected.green, accuracy: 0.01, file: file, line: line)
        XCTAssertEqual(actual.2, expected.blue, accuracy: 0.01, file: file, line: line)
    }

    func testSwitchRowHitLabelSelectedAndDisabledAlpha() {
        let row = ShinSwitchRow(theme: theme, title: "Notifications", subtitle: "Push", isOn: true, onToggle: { _ in })
        _ = host(row)
        assertHit44(row, "switchRow")
        assertLabelAndState(row, "switchRow", selected: true)
        row.setComponentEnabled(false)
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testSessionRowHitLabelSelectedAndDisabledAlpha() {
        let row = ShinSessionRow(theme: theme, title: "api", subtitle: "~/work/api", statusText: "Working", isSelected: true, unread: true, onTap: {})
        _ = host(row)
        assertHit44(row, "sessionRow")
        assertLabelAndState(row, "sessionRow", selected: true)
        XCTAssertTrue((row.accessibilityLabel ?? "").contains("api"))
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testComputerRowHitLabelAndDisabledAlpha() {
        let row = ShinComputerRow(theme: theme, title: "Mac mini", subtitle: "3 tabs · Connected", identityColor: theme.accent, onTap: {})
        _ = host(row)
        assertHit44(row, "computerRow")
        assertLabelAndState(row, "computerRow")
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testSpaceRowHitLabelAndDisabledAlpha() {
        let row = ShinSpaceRow(theme: theme, title: "workspace-lab", subtitle: "2 sessions", isExpanded: true, onTap: {})
        _ = host(row)
        assertHit44(row, "spaceRow")
        assertLabelAndState(row, "spaceRow")
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testDisclosureRowHitLabelExpandedAndDisabledAlpha() {
        var expanded: [Bool] = []
        let row = ShinDisclosureRow(theme: theme, title: "Advanced", isExpanded: false, onToggle: { expanded.append($0) })
        _ = host(row)
        assertHit44(row, "disclosureRow")
        assertLabelAndState(row, "disclosureRow")
        row.tapForTesting()
        XCTAssertEqual(expanded, [true])
        XCTAssertTrue(row.isRowExpanded)
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testValueRowHitLabelAndDisabledAlpha() {
        let row = ShinValueRow(theme: theme, title: "Appearance", value: "Shinphony Dark", onTap: {})
        _ = host(row)
        assertHit44(row, "valueRow")
        assertLabelAndState(row, "valueRow")
        XCTAssertEqual(row.accessibilityLabel, "Appearance, Shinphony Dark")
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testCheckRowHitLabelCheckedAndDisabledAlpha() {
        let row = ShinCheckRow(theme: theme, title: "Clean up", subtitle: "Trim wraps", isChecked: true, onToggle: { _ in })
        _ = host(row)
        assertHit44(row, "checkRow")
        assertLabelAndState(row, "checkRow", selected: true)
        row.setChecked(false)
        XCTAssertFalse(row.accessibilityTraits.contains(.selected))
        row.isEnabled = false
        XCTAssertEqual(row.alpha, 0.38, accuracy: 0.001)
    }

    func testPresentationalComponentsHaveLabels() {
        let status = ShinStatusLine(theme: theme, text: "Connected", color: theme.success)
        _ = host(status)
        XCTAssertEqual(status.accessibilityLabel, "Connected")
        XCTAssertTrue(status.accessibilityTraits.contains(.staticText))
        XCTAssertEqual(status.dotView.bounds.width, 6, accuracy: 0.5)

        let badge = ShinSourceBadge(theme: theme, text: "hc")
        _ = host(badge)
        XCTAssertEqual(badge.accessibilityLabel, "hc")
        XCTAssertTrue(badge.accessibilityTraits.contains(.staticText))

        let mark = ShinAgentMark(theme: theme, agent: "claude")
        hostLeadingOnly(mark)
        XCTAssertEqual(mark.accessibilityLabel, "Claude Code")
        XCTAssertEqual(mark.bounds.width, 20, accuracy: 0.5)

        let fallback = ShinAgentMark(theme: theme, agent: nil)
        hostLeadingOnly(fallback)
        XCTAssertEqual(fallback.accessibilityLabel, "Terminal")

        let section = ShinSectionLabel(theme: theme, title: "Servers")
        _ = host(section)
        assertHit44(section, "sectionLabel")
        XCTAssertEqual(section.accessibilityLabel, "SERVERS")
        XCTAssertTrue(section.accessibilityTraits.contains(.header))

        let error = ShinErrorMessage(theme: theme, message: "Could not connect")
        _ = host(error)
        XCTAssertTrue((error.accessibilityLabel ?? "").contains("Could not connect"))
    }

    func testFrameCanvasLipGeometry() {
        let frame = ShinFrameCanvasView(theme: theme)
        _ = host(frame)
        XCTAssertEqual(frame.lipView.bounds.height, ShinRadius.canvas, accuracy: 0.5)
        XCTAssertEqual(frame.lipView.layer.cornerRadius, ShinRadius.canvas, accuracy: 0.001)
        XCTAssertTrue(frame.lipView.layer.maskedCorners.contains(.layerMinXMinYCorner))
        XCTAssertTrue(frame.lipView.layer.maskedCorners.contains(.layerMaxXMinYCorner))
        XCTAssertFalse(frame.lipView.layer.maskedCorners.contains(.layerMinXMaxYCorner))
        XCTAssertEqual(frame.canvasView.backgroundColor, theme.canvas.uiColor)
        XCTAssertEqual(frame.backgroundColor, theme.frame.uiColor)
        XCTAssertEqual(frame.lipView.frame.minX, frame.canvasView.frame.minX)
        XCTAssertEqual(frame.lipView.frame.maxX, frame.canvasView.frame.maxX)
    }

    /// R3a (#686): one glass capsule for Needs You, voice and upload: ShinGlass with the opaque fallback, a pill
    /// (radius = half the height, continuous), a 44pt minimum height and shared insets.
    func testCapsuleSurfaceShape() {
        let noGlass = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
        let capsule = ShinCapsuleSurface(theme: theme, environment: noGlass)
        capsule.accessibilityLabel = "Needs you"
        _ = host(capsule)
        XCTAssertTrue(capsule.isOpaqueFallback)
        XCTAssertTrue(ShinGlass.isOpaqueFallback(capsule.glassView))
        XCTAssertEqual(capsule.glassView.contentView.backgroundColor, theme.raised.uiColor)
        XCTAssertEqual(capsule.glassView.layer.borderWidth, 0.5, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(capsule.bounds.height, ShinCapsuleSurface.minimumHeight)
        XCTAssertEqual(ShinCapsuleSurface.minimumHeight, 44)
        XCTAssertEqual(capsule.glassView.layer.cornerRadius, capsule.bounds.height / 2, accuracy: 0.5)
        XCTAssertEqual(capsule.glassView.layer.cornerCurve, .continuous)
        XCTAssertEqual(capsule.glassView.frame, capsule.bounds)
        XCTAssertEqual(ShinCapsuleSurface.contentInsets, NSDirectionalEdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
        XCTAssertEqual(capsule.accessibilityLabel, "Needs you")

        let reduced = ShinCapsuleSurface(
            theme: theme, environment: ShinGlassEnvironment(glassAvailable: true, reduceTransparency: true, increaseContrast: true))
        XCTAssertTrue(reduced.isOpaqueFallback, "Reduce Transparency falls back")
        XCTAssertEqual(reduced.glassView.layer.borderColor, theme.border.uiColor.cgColor, "Increase Contrast: border")
        XCTAssertFalse(ShinCapsuleSurface.animatesTransitions(reduceMotion: true))
        XCTAssertTrue(ShinCapsuleSurface.animatesTransitions(reduceMotion: false))
    }

    /// #876: on iOS 26+ the capsule surface is `.capsuleMax(ShinRadius.sheet)` via `cornerConfiguration`, the glass
    /// halo is not clipped, and layout never writes the legacy layer radius / shadow path onto the glass.
    func testCapsuleSurfaceUsesNativeCapsuleMaxCornersAndDoesNotClipGlassOnIOS26() throws {
        guard #available(iOS 26, *) else { throw XCTSkip("cornerConfiguration needs iOS 26") }
        let glass = ShinGlassEnvironment(glassAvailable: true, reduceTransparency: false, increaseContrast: false)
        let capsule = ShinCapsuleSurface(theme: theme, environment: glass)
        _ = host(capsule)
        XCTAssertFalse(capsule.isOpaqueFallback)
        XCTAssertFalse(capsule.glassView.clipsToBounds, "Liquid Glass halo must not be clipped")
        XCTAssertEqual(capsule.glassView.frame, capsule.bounds)
        XCTAssertEqual(capsule.glassView.effectiveRadius(corner: .allCorners),
                       min(CGFloat(ShinRadius.sheet), capsule.bounds.height / 2), accuracy: 0.5)
        XCTAssertEqual(capsule.glassView.layer.cornerRadius, 0, "no legacy radius on glass")
        XCTAssertNil(capsule.layer.shadowPath, "no fallback shadow path on glass")

        let tall = ShinCapsuleSurface(theme: theme, environment: glass)
        tall.heightAnchor.constraint(equalToConstant: 120).isActive = true
        _ = host(tall)
        XCTAssertEqual(tall.glassView.effectiveRadius(corner: .allCorners), CGFloat(ShinRadius.sheet), accuracy: 0.5,
                       "capsuleMax clamps at the sheet radius")
        XCTAssertFalse(tall.glassView.clipsToBounds)
    }

    func testToolSegmentedDesignUnifyFlowSubset() {
        let segmented = ShinToolSegmented(
            theme: theme,
            segments: [
                ShinToolSegment(systemImage: "terminal", label: "Terminal"),
                ShinToolSegment(systemImage: "folder", label: "Files"),
                ShinToolSegment(systemImage: "globe", label: "Web"),
            ],
            selectedIndex: 0, onSelect: { _ in })
        _ = host(segmented, width: 820)
        XCTAssertTrue(segmented.segmentControls[0].accessibilityTraits.contains(.selected))
        XCTAssertFalse(segmented.segmentControls[2].accessibilityTraits.contains(.selected))
        XCTAssertEqual(segmented.segmentControls[2].accessibilityLabel, "Web")
    }
}
#endif
