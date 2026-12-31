#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
final class OneListHomeViewController: UIViewController {
    let theme: ShinTheme
    let layout: G3Layout
    let material: G3Material

    init(theme: ShinTheme, layout: G3Layout, material: G3Material) {
        self.theme = theme
        self.layout = layout
        self.material = material
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }


    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = theme.frame.uiColor
        if layout == .pad {
            buildPadLayout()
        } else {
            let sidebar = g3SidebarController(
                theme, material: material, selectedInSidebar: false, scrollOffset: 130)
            g3Embed(self, sidebar, in: view)
        }
    }

    private func buildPadLayout() {
        let listPane = UIView()
        listPane.translatesAutoresizingMaskIntoConstraints = false
        listPane.backgroundColor = theme.frame.uiColor
        listPane.accessibilityIdentifier = "one-list.sidebar"
        view.addSubview(listPane)
        if material == .system {
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
            blur.translatesAutoresizingMaskIntoConstraints = false
            blur.accessibilityIdentifier = "one-list.sidebarMaterial"
            listPane.addSubview(blur)
            NSLayoutConstraint.activate([
                blur.leadingAnchor.constraint(equalTo: listPane.leadingAnchor),
                blur.trailingAnchor.constraint(equalTo: listPane.trailingAnchor),
                blur.topAnchor.constraint(equalTo: listPane.topAnchor),
                blur.bottomAnchor.constraint(equalTo: listPane.bottomAnchor),
            ])
        }
        let sidebar = g3SidebarController(
            theme, material: material, selectedInSidebar: true, scrollOffset: 260)
        g3Embed(self, sidebar, in: listPane)

        let detail = makeDetailPane()
        view.addSubview(detail)
        NSLayoutConstraint.activate([
            listPane.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            listPane.topAnchor.constraint(equalTo: view.topAnchor),
            listPane.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            listPane.widthAnchor.constraint(equalToConstant: 360),
            detail.leadingAnchor.constraint(equalTo: listPane.trailingAnchor),
            detail.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            detail.topAnchor.constraint(equalTo: view.topAnchor),
            detail.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeDetailPane() -> UIView {
        let pane = UIView()
        pane.translatesAutoresizingMaskIntoConstraints = false
        pane.backgroundColor = theme.frame.uiColor
        pane.accessibilityIdentifier = "one-list.detail"

        let topBar = UIView()
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.backgroundColor = theme.frame.uiColor
        topBar.accessibilityIdentifier = "one-list.detailTopBar"
        topBar.heightAnchor.constraint(equalToConstant: 64).isActive = true
        pane.addSubview(topBar)

        let title = g3Label(theme, "Fix login redirect", role: .pageTitle, color: theme.text)
        let subtitle = g3Label(theme, "shinphony · Mac mini", role: .caption, color: theme.textSecondary)
        let titleStack = UIStackView(arrangedSubviews: [title, subtitle])
        titleStack.translatesAutoresizingMaskIntoConstraints = false
        titleStack.axis = .vertical
        titleStack.spacing = 2
        titleStack.alignment = .leading
        topBar.addSubview(titleStack)

        let segmented = ShinToolSegmented(theme: theme, segments: [
            ShinToolSegment(systemImage: "terminal", label: "Terminal"),
            ShinToolSegment(systemImage: "folder", label: "Files"),
            ShinToolSegment(systemImage: "chevron.left.forwardslash.chevron.right", label: "Git"),
            ShinToolSegment(systemImage: "globe", label: "Web"),
            ShinToolSegment(systemImage: "tv", label: "Screen"),
        ], selectedIndex: 0, onSelect: { _ in })
        topBar.addSubview(segmented)

        let more = g3IconButton(theme, systemImage: "ellipsis", label: "Session actions")
        topBar.addSubview(more)

        let frameCanvas = ShinFrameCanvasView(theme: theme)
        frameCanvas.accessibilityIdentifier = "one-list.detailCanvas"
        pane.addSubview(frameCanvas)
        let lines = g3TerminalLines(theme)
        frameCanvas.addCanvasSubview(lines)

        NSLayoutConstraint.activate([
            topBar.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            topBar.topAnchor.constraint(equalTo: pane.topAnchor),
            titleStack.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 16),
            titleStack.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            segmented.leadingAnchor.constraint(equalTo: titleStack.trailingAnchor, constant: 16),
            segmented.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            segmented.trailingAnchor.constraint(lessThanOrEqualTo: more.leadingAnchor, constant: -8),
            more.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -8),
            more.leadingAnchor.constraint(equalTo: segmented.trailingAnchor, constant: 8),
            more.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            frameCanvas.leadingAnchor.constraint(equalTo: pane.leadingAnchor),
            frameCanvas.trailingAnchor.constraint(equalTo: pane.trailingAnchor),
            frameCanvas.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            frameCanvas.bottomAnchor.constraint(equalTo: pane.bottomAnchor),
            lines.leadingAnchor.constraint(equalTo: frameCanvas.canvasView.leadingAnchor, constant: 16),
            lines.topAnchor.constraint(equalTo: frameCanvas.lipView.bottomAnchor, constant: 16),
            lines.trailingAnchor.constraint(lessThanOrEqualTo: frameCanvas.canvasView.trailingAnchor, constant: -16),
        ])
        return pane
    }
}
#endif
