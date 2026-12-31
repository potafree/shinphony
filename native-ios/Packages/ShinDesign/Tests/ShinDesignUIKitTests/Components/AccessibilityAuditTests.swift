#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private final class GalleryViewController: UIViewController {
        let theme = ShinTheme.shinphonyDark
        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = theme.canvas.uiColor
            let category = traitCollection.preferredContentSizeCategory
            let primary = ShinPrimaryButton(theme: theme, title: "Continue working", onTap: {})
            let secondary = ShinSecondaryButton(theme: theme, title: "Cancel changes", onTap: {})
            let action = ShinTextAction(theme: theme, title: "Save configuration", confirm: true, onTap: {})
            let icon = ShinIconButton(theme: theme, systemImage: "plus", label: "New", onTap: {})
            let disabledIcon = ShinIconButton(theme: theme, systemImage: "trash", label: "Delete", onTap: {})
            disabledIcon.isEnabled = false
            let pill = ShinPillSegment(
                theme: theme, label: "OpenAI-compatible", isSelected: true, onSelect: { _ in })
            let pillOff = ShinPillSegment(
                theme: theme, label: "ElevenLabs", isSelected: false, onSelect: { _ in })
            let tool = ShinToolSegmented(
                theme: theme,
                segments: [
                    ShinToolSegment(systemImage: "terminal", label: "Terminal"),
                    ShinToolSegment(systemImage: "folder", label: "Files"),
                    ShinToolSegment(systemImage: "point.3.connected.trianglepath.dotted", label: "Git"),
                ],
                selectedIndex: 0,
                showLabels: !category.isAccessibilityCategory)
            let field = ShinTextField(
                theme: theme, label: "Host", text: "example.invalid",
                errorText: "Enter a reachable host name.")
            let session = ShinSessionRow(
                theme: theme, title: "Fix login redirect with a very long title",
                subtitle: "/Users/tester/projects/shinphony", statusText: "Working")
            let computer = ShinComputerRow(
                theme: theme, title: "Mac mini", subtitle: "Connected · 3 sessions")
            let space = ShinSpaceRow(
                theme: theme, title: "shinphony", subtitle: "4 conversations", isExpanded: true)
            let disclosure = ShinDisclosureRow(
                theme: theme, title: "Advanced options", isExpanded: false)
            let value = ShinValueRow(
                theme: theme, title: "Language", value: "English (United States)", onTap: {})
            let check = ShinCheckRow(
                theme: theme, title: "Keep unlocked for", subtitle: "Fifteen minutes", isChecked: true)
            let switchRow = ShinSwitchRow(
                theme: theme, title: "Enable post-processing", subtitle: "Uses the configured endpoint",
                isOn: true)
            let toggle = ShinSwitch(theme: theme, isOn: true)
            toggle.accessibilityLabel = "Skip preview"
            let section = ShinSectionLabel(theme: theme, title: "Speech engine")

            let stack = UIStackView(arrangedSubviews: [
                section, primary, secondary, action, icon, disabledIcon,
                pill, pillOff, tool, field, session, computer, space, disclosure,
                value, check, switchRow, toggle,
            ])
            stack.axis = .vertical
            stack.alignment = .fill
            stack.spacing = 12
            stack.translatesAutoresizingMaskIntoConstraints = false
            let scroll = UIScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(stack)
            view.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.topAnchor.constraint(equalTo: view.topAnchor),
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
                stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
                stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            ])
        }
    }

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    func testComponentsHaveNoAX3OrAX5Violations() {
        let reports = AccessibilityAudit.matrix("shindesign-components") {
            GalleryViewController()
        }
        assertClean(reports)
    }

    func testDisabledIconButtonUsesThemeTintUnderLightHostTraits() {
        let theme = ShinTheme.shinphonyDark
        let host = UIViewController()
        let button = ShinIconButton(theme: theme, systemImage: "plus", label: "New", onTap: {})
        button.translatesAutoresizingMaskIntoConstraints = false
        host.view.addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: host.view.leadingAnchor, constant: 16),
            button.topAnchor.constraint(equalTo: host.view.topAnchor, constant: 60),
        ])
        HostRender.host(host, size: HostRender.Device.iPhone.size, theme: .light)
        button.isEnabled = false
        XCTAssertEqual(button.alpha, 0.38, accuracy: 0.001)
        let transformer = button.configuration?.imageColorTransformer
        XCTAssertNotNil(transformer, "disabled icon colour must not depend on the light host trait")
        let resolved = transformer?(theme.textSecondary.uiColor)
        XCTAssertEqual(resolved, theme.textSecondary.uiColor)
        let identity = UIConfigurationColorTransformer { _ in theme.textSecondary.uiColor }
        XCTAssertEqual(identity(theme.textSecondary.uiColor), theme.textSecondary.uiColor)
    }
}
#endif
