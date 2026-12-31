#if canImport(UIKit)
import ShinDesign
import UIKit

enum G3Layout {
    case phone
    case pad
}

enum G3Material {
    case selfDrawn
    case system
}

@MainActor
func g3Label(_ theme: ShinTheme, _ text: String, role: ShinTextRole, color: ShinColor) -> UILabel {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.text = text
    label.font = ShinTypography.font(for: role)
    label.textColor = color.uiColor
    label.numberOfLines = 1
    label.lineBreakMode = .byTruncatingTail
    label.setContentCompressionResistancePriority(.required, for: .horizontal)
    label.isAccessibilityElement = false
    return label
}

@MainActor
func g3MonoLabel(_ theme: ShinTheme, _ text: String, color: ShinColor, size: CGFloat = 13) -> UILabel {
    let label = UILabel()
    label.translatesAutoresizingMaskIntoConstraints = false
    label.text = text
    label.font = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
    label.textColor = color.uiColor
    label.numberOfLines = 1
    label.lineBreakMode = .byTruncatingTail
    label.isAccessibilityElement = false
    return label
}

@MainActor
func g3IconButton(_ theme: ShinTheme, systemImage: String, label: String) -> ShinIconButton {
    let button = ShinIconButton(theme: theme, systemImage: systemImage, label: label, onTap: {})
    button.translatesAutoresizingMaskIntoConstraints = false
    button.widthAnchor.constraint(equalToConstant: 44).isActive = true
    button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    return button
}

@MainActor
func g3KeyButton(_ theme: ShinTheme, title: String? = nil, systemImage: String? = nil, label: String) -> UIButton {
    let button = UIButton(type: .system)
    button.translatesAutoresizingMaskIntoConstraints = false
    if let title {
        button.setTitle(title, for: .normal)
        button.titleLabel?.font = ShinTypography.font(for: .secondary)
    }
    if let systemImage {
        button.setImage(UIImage(systemName: systemImage), for: .normal)
    }
    button.tintColor = theme.text.uiColor
    button.setTitleColor(theme.text.uiColor, for: .normal)
    button.accessibilityLabel = label
    button.isAccessibilityElement = true
    button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    return button
}

@MainActor
func g3TerminalLines(_ theme: ShinTheme) -> UIStackView {
    let lines: [(String, ShinColor)] = [
        ("alex@mac-mini:~/code/web-app$ npm test", theme.text),
        ("", theme.text),
        ("PASS  src/login.test.ts (12 tests)", theme.success),
        ("Test Suites: 1 passed, 1 total", theme.textSecondary),
        ("Time:        2.41 s", theme.textSecondary),
        ("", theme.text),
        ("alex@mac-mini:~/code/web-app$ ", theme.text),
    ]
    let stack = UIStackView()
    stack.translatesAutoresizingMaskIntoConstraints = false
    stack.axis = .vertical
    stack.spacing = 6
    stack.alignment = .leading
    stack.isAccessibilityElement = false
    for (text, color) in lines {
        stack.addArrangedSubview(g3MonoLabel(theme, text.isEmpty ? " " : text, color: color))
    }
    let cursor = UIView()
    cursor.translatesAutoresizingMaskIntoConstraints = false
    cursor.backgroundColor = theme.accent.uiColor
    cursor.widthAnchor.constraint(equalToConstant: 8).isActive = true
    cursor.heightAnchor.constraint(equalToConstant: 16).isActive = true
    cursor.accessibilityIdentifier = "terminal.cursor"
    stack.addArrangedSubview(cursor)
    return stack
}

@MainActor
func g3MakeListScroll(_ theme: ShinTheme, selectedInSidebar: Bool) -> UIScrollView {
    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.accessibilityIdentifier = "one-list.scroll"
    scroll.contentInsetAdjustmentBehavior = .never

    var rows: [(UIView, CGFloat)] = []
    func add(_ view: UIView, indent: CGFloat = 0) { rows.append((view, indent)) }
    func sessionRow(
        _ title: String, _ subtitle: String, _ status: String,
        monogram: String? = nil, unread: Bool = false, selected: Bool = false
    ) -> ShinSessionRow {
        let row = ShinSessionRow(
            theme: theme, title: title, subtitle: subtitle, statusText: status,
            isSelected: selected, unread: unread, agentMonogram: monogram, onTap: {})
        let dot: ShinColor
        switch status {
        case "Needs you": dot = theme.warning
        case "Done": dot = theme.success
        default: dot = theme.textSecondary
        }
        row.statusDotView.backgroundColor = dot.uiColor
        return row
    }

    add(ShinSectionLabel(theme: theme, title: "NEEDS YOU"))
    add(sessionRow("Fix login redirect", "“Allow running npm test?”", "Needs you", monogram: "C", unread: true))
    add(g3MonoLabel(theme, "web-app · Mac mini · 2m", color: theme.textSecondary, size: 12), indent: 32)

    add(ShinSectionLabel(theme: theme, title: "RECENT"))
    add(sessionRow("Refactor relay tests", "relay · devbox · now", "Working", monogram: "X"))
    add(sessionRow("Shell", "~ · Mac mini · 1h", "Idle", monogram: "$"))

    add(ShinComputerRow(
        theme: theme, title: "Mac mini",
        subtitle: "Connected · \(G3ExampleData.user)@\(G3ExampleData.macMiniHost)",
        identityColor: theme.accent, onTap: {}))
    add(ShinSpaceRow(
        theme: theme, title: "shinphony", subtitle: "herdr · 3 sessions", isExpanded: true, onTap: {}), indent: 24)

    let treeFix = sessionRow(
        "Fix login redirect", "web-app · Mac mini · 2m", "Needs you",
        monogram: "C", unread: true, selected: selectedInSidebar)
    if selectedInSidebar {
        let wrapper = UIView()
        wrapper.translatesAutoresizingMaskIntoConstraints = false
        wrapper.backgroundColor = theme.selectedSurface.uiColor
        wrapper.layer.cornerRadius = ShinRadius.control
        wrapper.accessibilityIdentifier = "one-list.selectedRow"
        wrapper.addSubview(treeFix)
        NSLayoutConstraint.activate([
            treeFix.leadingAnchor.constraint(equalTo: wrapper.leadingAnchor, constant: 8),
            treeFix.trailingAnchor.constraint(equalTo: wrapper.trailingAnchor, constant: -8),
            treeFix.topAnchor.constraint(equalTo: wrapper.topAnchor),
            treeFix.bottomAnchor.constraint(equalTo: wrapper.bottomAnchor),
        ])
        add(wrapper, indent: 40)
    } else {
        add(treeFix, indent: 40)
    }
    add(sessionRow("Update docs", "docs · Mac mini · 26m", "Done", monogram: "C", unread: true), indent: 40)
    add(ShinDisclosureRow(theme: theme, title: "└ 2 helpers", isExpanded: false, onToggle: { _ in }), indent: 40)
    add(ShinSpaceRow(
        theme: theme, title: "api", subtitle: "Rex · 1 session", isExpanded: true, onTap: {}), indent: 24)
    add(sessionRow("Refactor relay tests", "relay · Mac mini · now", "Working", monogram: "X"), indent: 40)
    add(ShinDisclosureRow(theme: theme, title: "Other terminals (2)", isExpanded: false, onToggle: { _ in }), indent: 24)
    add(ShinDisclosureRow(theme: theme, title: "Older (5)", isExpanded: false, onToggle: { _ in }), indent: 24)

    add(ShinComputerRow(
        theme: theme, title: "devbox",
        subtitle: "as of 3m · \(G3ExampleData.user)@\(G3ExampleData.devboxHost)",
        identityColor: theme.textSecondary, onTap: {}))
    add(ShinSpaceRow(
        theme: theme, title: "relay", subtitle: "herdr · 4 sessions", isExpanded: false, onTap: {}), indent: 24)

    var previous = scroll.contentLayoutGuide.topAnchor
    for index in rows.indices {
        let (row, indent) = rows[index]
        row.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16 + indent),
            row.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor, constant: -16),
            row.topAnchor.constraint(equalTo: previous, constant: index == 0 ? 16 : 8),
            row.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -(32 + indent)),
            row.bottomAnchor.constraint(lessThanOrEqualTo: scroll.contentLayoutGuide.bottomAnchor),
        ])
        previous = row.bottomAnchor
    }
    previous.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16).isActive = true
    return scroll
}

@MainActor
func g3SelfDrawnBar(_ theme: ShinTheme) -> UIView {
    let bar = UIView()
    bar.translatesAutoresizingMaskIntoConstraints = false
    bar.backgroundColor = theme.frame.uiColor
    bar.accessibilityIdentifier = "one-list.selfdrawnbar"
    let title = g3Label(theme, "Shinphony", role: .pageTitle, color: theme.text)
    let plus = g3IconButton(theme, systemImage: "plus", label: "New session or add computer")
    let more = g3IconButton(theme, systemImage: "ellipsis.circle", label: "Settings, Pro, help")
    bar.addSubview(title)
    bar.addSubview(plus)
    bar.addSubview(more)
    NSLayoutConstraint.activate([
        bar.heightAnchor.constraint(equalToConstant: 56),
        title.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16),
        title.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        more.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
        more.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        plus.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -4),
        plus.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
    ])
    return bar
}

@MainActor
func g3Embed(_ parent: UIViewController, _ child: UIViewController, in container: UIView) {
    parent.addChild(child)
    child.view.translatesAutoresizingMaskIntoConstraints = false
    container.addSubview(child.view)
    NSLayoutConstraint.activate([
        child.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
        child.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
        child.view.topAnchor.constraint(equalTo: container.topAnchor),
        child.view.bottomAnchor.constraint(equalTo: container.bottomAnchor),
    ])
    child.didMove(toParent: parent)
}


@MainActor
func g3SidebarController(
    _ theme: ShinTheme, material: G3Material, selectedInSidebar: Bool, scrollOffset: CGFloat
) -> UIViewController {
    let content = G3ListContentViewController(
        theme: theme, material: material, selectedInSidebar: selectedInSidebar, scrollOffset: scrollOffset)
    guard material == .system else { return content }
    let nav = UINavigationController(rootViewController: content)
    let appearance = UINavigationBarAppearance()
    appearance.configureWithDefaultBackground()
    appearance.backgroundEffect = UIBlurEffect(style: .systemMaterial)
    appearance.backgroundColor = UIColor.systemBackground.withAlphaComponent(0.72)
    appearance.titleTextAttributes = [
        .foregroundColor: theme.text.uiColor,
        .font: ShinTypography.font(for: .pageTitle),
    ]
    nav.navigationBar.standardAppearance = appearance
    nav.navigationBar.scrollEdgeAppearance = appearance
    nav.navigationBar.compactAppearance = appearance
    return nav
}
#endif
