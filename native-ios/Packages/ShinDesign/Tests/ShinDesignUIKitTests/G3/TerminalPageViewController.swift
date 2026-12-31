#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
final class TerminalPageViewController: UIViewController {
    let theme: ShinTheme
    let layout: G3Layout

    init(theme: ShinTheme, layout: G3Layout) {
        self.theme = theme
        self.layout = layout
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }


    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.frame.uiColor
        if layout == .pad {
            buildPadLayout()
        } else {
            buildPhoneLayout(detached: true)
        }
    }

    private func buildPhoneLayout(detached: Bool) {
        let topBar = makeTopBar(showBack: true, showSegments: false)
        view.addSubview(topBar)
        let frameCanvas = ShinFrameCanvasView(theme: theme)
        frameCanvas.accessibilityIdentifier = "terminal-page.canvas"
        view.addSubview(frameCanvas)
        let lines = g3TerminalLines(theme)
        frameCanvas.addCanvasSubview(lines)
        let keyBar = makeKeyBar()
        view.addSubview(keyBar)
        NSLayoutConstraint.activate([
            topBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            topBar.topAnchor.constraint(equalTo: view.topAnchor),
            frameCanvas.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            frameCanvas.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            frameCanvas.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            frameCanvas.bottomAnchor.constraint(equalTo: keyBar.topAnchor),
            keyBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            keyBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            keyBar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            lines.leadingAnchor.constraint(equalTo: frameCanvas.canvasView.leadingAnchor, constant: 16),
            lines.topAnchor.constraint(equalTo: frameCanvas.lipView.bottomAnchor, constant: 16),
            lines.trailingAnchor.constraint(lessThanOrEqualTo: frameCanvas.canvasView.trailingAnchor, constant: -16),
        ])
    }

    private func buildPadLayout() {
        let listPane = UIView()
        listPane.translatesAutoresizingMaskIntoConstraints = false
        listPane.backgroundColor = theme.frame.uiColor
        listPane.accessibilityIdentifier = "terminal-page.sidebar"
        view.addSubview(listPane)
        let sidebar = g3SidebarController(
            theme, material: .system, selectedInSidebar: true, scrollOffset: 260)
        g3Embed(self, sidebar, in: listPane)

        let detail = UIView()
        detail.translatesAutoresizingMaskIntoConstraints = false
        detail.backgroundColor = theme.frame.uiColor
        detail.accessibilityIdentifier = "terminal-page.detail"
        view.addSubview(detail)

        let topBar = makeTopBar(showBack: false, showSegments: true)
        detail.addSubview(topBar)
        let frameCanvas = ShinFrameCanvasView(theme: theme)
        frameCanvas.accessibilityIdentifier = "terminal-page.canvas"
        detail.addSubview(frameCanvas)
        let lines = g3TerminalLines(theme)
        frameCanvas.addCanvasSubview(lines)
        let keyBar = makeKeyBar()
        detail.addSubview(keyBar)
        NSLayoutConstraint.activate([
            listPane.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listPane.topAnchor.constraint(equalTo: view.topAnchor),
            listPane.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            listPane.widthAnchor.constraint(equalToConstant: 360),
            detail.leadingAnchor.constraint(equalTo: listPane.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            detail.topAnchor.constraint(equalTo: view.topAnchor),
            detail.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            topBar.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            topBar.topAnchor.constraint(equalTo: detail.topAnchor),
            frameCanvas.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            frameCanvas.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            frameCanvas.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            frameCanvas.bottomAnchor.constraint(equalTo: keyBar.topAnchor),
            keyBar.leadingAnchor.constraint(equalTo: detail.leadingAnchor),
            keyBar.trailingAnchor.constraint(equalTo: detail.trailingAnchor),
            keyBar.bottomAnchor.constraint(equalTo: detail.bottomAnchor),
            lines.leadingAnchor.constraint(equalTo: frameCanvas.canvasView.leadingAnchor, constant: 16),
            lines.topAnchor.constraint(equalTo: frameCanvas.lipView.bottomAnchor, constant: 16),
            lines.trailingAnchor.constraint(lessThanOrEqualTo: frameCanvas.canvasView.trailingAnchor, constant: -16),
        ])
    }

    private func makeTopBar(showBack: Bool, showSegments: Bool) -> UIView {
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.backgroundColor = theme.frame.uiColor
        bar.accessibilityIdentifier = "terminal-page.topbar"
        bar.heightAnchor.constraint(equalToConstant: 64).isActive = true

        let titleButton = UIButton(type: .system)
        titleButton.translatesAutoresizingMaskIntoConstraints = false
        var titleConfig = UIButton.Configuration.plain()
        titleConfig.title = "Fix login redirect"
        titleConfig.image = UIImage(systemName: "chevron.down")
        titleConfig.imagePlacement = .trailing
        titleConfig.imagePadding = 6
        titleConfig.contentInsets = .zero
        let titleFont = ShinTypography.font(for: .pageTitle)
        titleConfig.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { _ in
            var container = AttributeContainer()
            container.font = titleFont
            return container
        }
        titleButton.configuration = titleConfig
        titleButton.tintColor = theme.text.uiColor
        titleButton.setTitleColor(theme.text.uiColor, for: .normal)
        titleButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        titleButton.accessibilityLabel = "Fix login redirect, switch session"
        titleButton.contentHorizontalAlignment = .leading
        titleButton.semanticContentAttribute = .forceLeftToRight
        let subtitle = g3Label(theme, "shinphony · Mac mini", role: .caption, color: theme.textSecondary)
        let titleStack = UIStackView(arrangedSubviews: [titleButton, subtitle])
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.alignment = .leading
        bar.addSubview(titleStack)

        let more = g3IconButton(theme, systemImage: "ellipsis", label: "Session actions")
        bar.addSubview(more)

        var constraints: [NSLayoutConstraint] = [
            more.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
            more.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            titleStack.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
        ]
        if showBack {
            let back = g3IconButton(theme, systemImage: "chevron.left", label: "Back to list")
            let g3DotDiameter: CGFloat = 6
            let dot = UIView()
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.backgroundColor = theme.accent.uiColor
            dot.layer.cornerRadius = g3DotDiameter / 2
            dot.widthAnchor.constraint(equalToConstant: g3DotDiameter).isActive = true
            dot.heightAnchor.constraint(equalToConstant: g3DotDiameter).isActive = true
            dot.accessibilityIdentifier = "terminal-page.needsYouDot"
            bar.addSubview(back)
            bar.addSubview(dot)
            constraints += [
                back.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8),
                back.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                dot.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: -14),
                dot.topAnchor.constraint(equalTo: back.topAnchor, constant: 8),
                titleStack.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 4),
            ]
        } else {
            constraints.append(titleStack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 16))
        }
        if showSegments {
            let segmented = ShinToolSegmented(theme: theme, segments: [
                ShinToolSegment(systemImage: "terminal", label: "Terminal"),
                ShinToolSegment(systemImage: "folder", label: "Files"),
                ShinToolSegment(systemImage: "chevron.left.forwardslash.chevron.right", label: "Git"),
                ShinToolSegment(systemImage: "globe", label: "Web"),
                ShinToolSegment(systemImage: "tv", label: "Screen"),
            ], selectedIndex: 0, onSelect: { _ in })
            segmented.accessibilityIdentifier = "terminal-page.toolSegmented"
            bar.addSubview(segmented)
            constraints += [
                segmented.leadingAnchor.constraint(equalTo: titleStack.trailingAnchor, constant: 16),
                segmented.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
                segmented.trailingAnchor.constraint(lessThanOrEqualTo: more.leadingAnchor, constant: -8),
                more.leadingAnchor.constraint(equalTo: segmented.trailingAnchor, constant: 8),
            ]
        } else {
            let tools = g3IconButton(theme, systemImage: "keyboard", label: "Current tool: Terminal")
            tools.accessibilityIdentifier = "terminal-page.tools"
            bar.addSubview(tools)
            constraints += [
                tools.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -4),
                tools.leadingAnchor.constraint(greaterThanOrEqualTo: titleStack.trailingAnchor, constant: 8),
                tools.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            ]
        }
        NSLayoutConstraint.activate(constraints)
        return bar
    }

    private func makeKeyBar() -> UIView {
        let bar = UIView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        bar.backgroundColor = theme.frame.uiColor
        bar.accessibilityIdentifier = "terminal-page.keybar"
        bar.heightAnchor.constraint(equalToConstant: 56).isActive = true

        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 4
        stack.distribution = .fillEqually
        bar.addSubview(stack)

        let keys: [(String?, String?, String)] = [
            (nil, "keyboard.chevron.compact.down", "Hide keyboard"),
            (nil, "paperclip", "Attach file"),
            (nil, "square.and.pencil", "Compose"),
            ("esc", nil, "Escape"),
            ("tab", nil, "Tab"),
            ("ctrl", nil, "Control"),
            (nil, "chevron.left", "Left arrow"),
            (nil, "chevron.down", "Down arrow"),
            (nil, "chevron.up", "Up arrow"),
            (nil, "chevron.right", "Right arrow"),
            (nil, "mic.fill", "Dictate"),
            (nil, "return", "Send return"),
        ]
        for (title, image, label) in keys {
            let button = g3KeyButton(theme, title: title, systemImage: image, label: label)
            if label == "Dictate" {
                button.tintColor = theme.accent.uiColor
            }
            stack.addArrangedSubview(button)
        }
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 8),
            stack.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -8),
            stack.topAnchor.constraint(equalTo: bar.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -4),
        ])
        return bar
    }
}
#endif
