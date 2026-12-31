#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ComponentGalleryTests: XCTestCase {
    private final class Gallery: UIViewController {
        let theme: ShinTheme
        init(theme: ShinTheme) { self.theme = theme; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = theme.frame.uiColor
            let scroll = UIScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: view.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])

            let frameCanvas = ShinFrameCanvasView(theme: theme)
            frameCanvas.accessibilityIdentifier = "gallery.frameCanvas"
            let inner = UILabel()
            inner.text = "Canvas content"
            inner.font = ShinTypography.font(for: .body)
            inner.textColor = theme.text.uiColor
            frameCanvas.addCanvasSubview(inner)
            inner.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                inner.leadingAnchor.constraint(equalTo: frameCanvas.canvasView.leadingAnchor, constant: 16),
                inner.topAnchor.constraint(equalTo: frameCanvas.lipView.bottomAnchor, constant: 12),
                inner.bottomAnchor.constraint(equalTo: frameCanvas.canvasView.bottomAnchor, constant: -12),
            ])

            let capsule = ShinCapsuleSurface(theme: theme)
            capsule.accessibilityIdentifier = "gallery.capsule"
            let capsuleLabel = UILabel()
            capsuleLabel.text = "2 agents need you"
            capsuleLabel.font = ShinTypography.font(for: .secondary)
            capsuleLabel.textColor = theme.text.uiColor
            capsule.addSubview(capsuleLabel)
            capsuleLabel.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                capsuleLabel.centerXAnchor.constraint(equalTo: capsule.centerXAnchor),
                capsuleLabel.centerYAnchor.constraint(equalTo: capsule.centerYAnchor),
                capsule.heightAnchor.constraint(equalToConstant: 44),
            ])

            var views: [UIView] = []
            for view in [
                frameCanvas,
                ShinPrimaryButton(theme: theme, title: "Continue", onTap: {}),
                ShinSecondaryButton(theme: theme, title: "Cancel", onTap: {}),
                ShinTextAction(theme: theme, title: "Save", confirm: true, onTap: {}),
                ShinIconButton(theme: theme, systemImage: "plus", label: "New session", onTap: {}),
                ShinPillSegment(theme: theme, label: "Password", isSelected: true, onSelect: { _ in }),
                ShinToolSegmented(theme: theme, segments: [
                    ShinToolSegment(systemImage: "terminal", label: "Terminal"),
                    ShinToolSegment(systemImage: "folder", label: "Files"),
                    ShinToolSegment(systemImage: "globe", label: "Web"),
                ], selectedIndex: 0, onSelect: { _ in }),
                ShinTextField(theme: theme, label: "Name", placeholder: "Mac mini"),
                ShinTextField(theme: theme, label: "Port", text: "22", errorText: "Use a port from 1 to 65535"),
                ShinSwitchRow(theme: theme, title: "Notifications", subtitle: "Push for sessions that need you", isOn: true, onToggle: { _ in }),
                ShinSessionRow(theme: theme, title: "api", subtitle: "~/work/api · claude", statusText: "Working", isSelected: true, unread: true, agentMonogram: "Cl", onTap: {}),
                ShinComputerRow(theme: theme, title: "Mac mini", subtitle: "3 tabs · Connected", identityColor: theme.accent, onTap: {}),
                ShinSpaceRow(theme: theme, title: "workspace-lab", subtitle: "2 sessions", isExpanded: true, onTap: {}),
                ShinDisclosureRow(theme: theme, title: "Advanced", isExpanded: false, onToggle: { _ in }),
                ShinValueRow(theme: theme, title: "Appearance", value: "Shinphony Dark", onTap: {}),
                ShinCheckRow(theme: theme, title: "Clean up & copy", subtitle: "Join wrapped lines", isChecked: true, onToggle: { _ in }),
                ShinSectionLabel(theme: theme, title: "Servers"),
                ShinStatusLine(theme: theme, text: "Connected", color: theme.success),
                ShinSourceBadge(theme: theme, text: "hc"),
                ShinAgentMark(theme: theme, agent: "codex"),
                ShinAgentMark(theme: theme, agent: nil),
                ShinErrorMessage(theme: theme, message: "Could not connect to this computer"),
                capsule,
                ShinMiddleEllipsisLabel(theme: theme, text: "/Users/me/projects/shinphony-workspace-lab"),
            ] as [UIView] {
                views.append(view)
            }
            var previousBottom = scroll.contentLayoutGuide.topAnchor
            for (index, arranged) in views.enumerated() {
                arranged.translatesAutoresizingMaskIntoConstraints = false
                scroll.addSubview(arranged)
                var constraints: [NSLayoutConstraint] = [
                    arranged.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
                    arranged.topAnchor.constraint(equalTo: previousBottom, constant: index == 0 ? 16 : 12),
                ]
                if !(arranged is ShinIconButton || arranged is ShinAgentMark || arranged is ShinStatusLine
                    || arranged is ShinSourceBadge || arranged is ShinPillSegment || arranged is ShinToolSegmented) {
                    constraints.append(
                        arranged.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32))
                }
                NSLayoutConstraint.activate(constraints)
                previousBottom = arranged.bottomAnchor
            }
            previousBottom.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16).isActive = true
        }
    }

    func testGalleryRendersEightCombinations() throws {
        let themes: [(String, ShinTheme)] = [
            ("shinphony-dark", .shinphonyDark),
            ("solarized-light", .solarizedLight),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraExtraLarge),
        ]
        var written = 0
        for (themeName, theme) in themes {
            for (categoryName, category) in categories {
                for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                    let name = "nr04-gallery-\(themeName)-\(categoryName)-\(device.name)"
                    let data = try HostRender.png(
                        of: Gallery(theme: theme), size: device.size,
                        theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 5000, name)
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(data, name: name, to: directory)
                        written += 1
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 8)
        }
    }

    /// D1 type ramp and D2 glass primitives, glass and opaque fallback side by side.
    private final class TypeAndGlass: UIViewController {
        let theme: ShinTheme
        init(theme: ShinTheme) { self.theme = theme; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = theme.canvas.uiColor
            let scroll = UIScrollView()
            scroll.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scroll)
            let stack = UIStackView()
            stack.axis = .vertical
            stack.spacing = 12
            stack.translatesAutoresizingMaskIntoConstraints = false
            scroll.addSubview(stack)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: view.topAnchor),
                scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor, constant: 16),
                stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
                stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -16),
                stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32),
            ])
            let category = traitCollection.preferredContentSizeCategory
            let card = UIView()
            card.backgroundColor = theme.raised.uiColor
            ShinGlass.applyContinuousCorners(to: card, radius: ShinRadius.cardContinuous)
            card.layer.borderWidth = 0.5
            card.layer.borderColor = theme.cardBorder.uiColor.cgColor
            let ramp = UIStackView()
            ramp.axis = .vertical
            ramp.spacing = 6
            ramp.translatesAutoresizingMaskIntoConstraints = false
            card.addSubview(ramp)
            NSLayoutConstraint.activate([
                ramp.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
                ramp.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
                ramp.topAnchor.constraint(equalTo: card.topAnchor, constant: 12),
                ramp.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -12),
            ])
            for role in ShinTextRole.designRoles {
                let label = UILabel()
                label.numberOfLines = 0
                label.text = role == .monoMeta ? "~/work/api · mac-mini:22" : "\(role) \(Int(ShinTypography.spec(role).baseSize))"
                label.font = ShinTypography.font(for: role, category: category)
                label.textColor = (role == .subheadline || role == .footnote || role == .caption || role == .monoMeta)
                    ? theme.textSecondary.uiColor : theme.text.uiColor
                ramp.addArrangedSubview(label)
            }
            stack.addArrangedSubview(card)

            let accentLine = UILabel()
            accentLine.numberOfLines = 0
            accentLine.text = "Inverse accent · Connected"
            accentLine.font = ShinTypography.font(for: .body, category: category)
            accentLine.textColor = theme.accent.uiColor
            stack.addArrangedSubview(accentLine)

            let glassOn = ShinGlassEnvironment(glassAvailable: ShinGlassEnvironment.current.glassAvailable,
                                               reduceTransparency: false, increaseContrast: false)
            let glassOff = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
            for (name, env) in [("glass", glassOn), ("fallback", glassOff)] {
                let capsule = ShinGlass.makeGlassView(style: .regular, tint: nil, theme: theme, environment: env)
                capsule.accessibilityIdentifier = "gallery.glass.\(name)"
                let label = UILabel()
                label.numberOfLines = 0
                label.text = "2 agents need you (\(name))"
                label.font = ShinTypography.font(for: .subheadline, category: category)
                label.textColor = theme.text.uiColor
                label.translatesAutoresizingMaskIntoConstraints = false
                capsule.contentView.addSubview(label)
                NSLayoutConstraint.activate([
                    label.leadingAnchor.constraint(equalTo: capsule.contentView.leadingAnchor, constant: 16),
                    label.trailingAnchor.constraint(equalTo: capsule.contentView.trailingAnchor, constant: -16),
                    label.topAnchor.constraint(equalTo: capsule.contentView.topAnchor, constant: 12),
                    label.bottomAnchor.constraint(equalTo: capsule.contentView.bottomAnchor, constant: -12),
                ])
                stack.addArrangedSubview(capsule)
                stack.addArrangedSubview(ShinGlassButton(theme: theme, title: "Pair a Computer (\(name))", prominent: true, environment: env))
                stack.addArrangedSubview(ShinGlassButton(theme: theme, title: "Connect with SSH (\(name))", prominent: false, environment: env))
            }
        }
    }

    /// R1 Tier A: App appearances (appLight, appDark) at default and AX3, type ramp + glass and the full component set.
    func testGalleryRendersAppAppearances() throws {
        let themes: [(String, ShinTheme)] = [("app-light", .appLight), ("app-dark", .appDark)]
        let categories: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraLarge)]
        var written = 0
        for (themeName, theme) in themes {
            for (categoryName, category) in categories {
                for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                    let scenes: [(String, UIViewController)] = [
                        ("r1-type-glass", TypeAndGlass(theme: theme)),
                        ("r1-components", Gallery(theme: theme)),
                    ]
                    for (scene, controller) in scenes {
                        let name = "\(scene)-\(themeName)-\(categoryName)-\(device.name)"
                        let data = try HostRender.png(
                            of: controller, size: device.size,
                            theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 5000, name)
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(data, name: name, to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 16)
        }
    }
}
#endif
