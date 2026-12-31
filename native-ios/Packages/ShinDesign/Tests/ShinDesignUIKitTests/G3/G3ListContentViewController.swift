#if canImport(UIKit)
import ShinDesign
import UIKit

@MainActor
final class G3ListContentViewController: UIViewController {
    let theme: ShinTheme
    let material: G3Material
    let selectedInSidebar: Bool
    let scrollOffset: CGFloat
    var listScroll: UIScrollView?

    init(theme: ShinTheme, material: G3Material, selectedInSidebar: Bool, scrollOffset: CGFloat) {
        self.theme = theme
        self.material = material
        self.selectedInSidebar = selectedInSidebar
        self.scrollOffset = scrollOffset
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = material == .system ? .clear : theme.frame.uiColor
        let scroll = g3MakeListScroll(theme, selectedInSidebar: selectedInSidebar)
        scroll.backgroundColor = .clear
        listScroll = scroll
        view.addSubview(scroll)
        let barTop: NSLayoutConstraint
        if material == .selfDrawn {
            let bar = g3SelfDrawnBar(theme)
            view.addSubview(bar)
            NSLayoutConstraint.activate([
                bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                bar.topAnchor.constraint(equalTo: view.topAnchor),
            ])
            barTop = scroll.topAnchor.constraint(equalTo: bar.bottomAnchor)
        } else {
            navigationItem.title = "Shinphony"
            let plus = UIBarButtonItem(
                image: UIImage(systemName: "plus"), style: .plain, target: nil, action: nil)
            plus.accessibilityLabel = "New session or add computer"
            let more = UIBarButtonItem(
                image: UIImage(systemName: "ellipsis.circle"), style: .plain, target: nil, action: nil)
            more.accessibilityLabel = "Settings, Pro, help"
            navigationItem.rightBarButtonItems = [more, plus]
            scroll.contentInsetAdjustmentBehavior = .automatic
            let overlay = makeSystemMaterialBar()
            view.addSubview(overlay)
            NSLayoutConstraint.activate([
                overlay.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                overlay.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                overlay.topAnchor.constraint(equalTo: view.topAnchor),
            ])
            barTop = scroll.topAnchor.constraint(equalTo: view.topAnchor)
        }
        NSLayoutConstraint.activate([
            barTop,
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    private func makeSystemMaterialBar() -> UIView {
        let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        blur.translatesAutoresizingMaskIntoConstraints = false
        blur.accessibilityIdentifier = "one-list.navbar"
        let title = g3Label(theme, "Shinphony", role: .pageTitle, color: theme.text)
        let plus = g3IconButton(theme, systemImage: "plus", label: "New session or add computer")
        let more = g3IconButton(theme, systemImage: "ellipsis.circle", label: "Settings, Pro, help")
        blur.contentView.addSubview(title)
        blur.contentView.addSubview(plus)
        blur.contentView.addSubview(more)
        let hairline = UIView()
        hairline.translatesAutoresizingMaskIntoConstraints = false
        hairline.backgroundColor = theme.hairline.uiColor
        hairline.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
        blur.contentView.addSubview(hairline)
        NSLayoutConstraint.activate([
            blur.heightAnchor.constraint(equalToConstant: 56),
            title.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor, constant: 16),
            title.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
            more.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor, constant: -8),
            more.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
            plus.trailingAnchor.constraint(equalTo: more.leadingAnchor, constant: -4),
            plus.centerYAnchor.constraint(equalTo: blur.contentView.centerYAnchor),
            hairline.leadingAnchor.constraint(equalTo: blur.contentView.leadingAnchor),
            hairline.trailingAnchor.constraint(equalTo: blur.contentView.trailingAnchor),
            hairline.bottomAnchor.constraint(equalTo: blur.contentView.bottomAnchor),
        ])
        return blur
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let scroll = listScroll else { return }
        let target = material == .selfDrawn ? scrollOffset - 56 : scrollOffset - 100
        if abs(scroll.contentOffset.y - target) > 0.5 {
            scroll.contentOffset.y = target
        }
    }

}
#endif
