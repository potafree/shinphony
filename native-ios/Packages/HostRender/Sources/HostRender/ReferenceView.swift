#if canImport(UIKit)
import UIKit

extension HostRender {
    /// The three views of the host-render trust check: the same views are rendered on the Mac host and in a simulator,
    /// and their text baselines and control frames are compared.
    public enum ReferenceView: String, CaseIterable, Sendable {
        case textRoles
        case controls
        case groupedList

        @MainActor
        public func makeViewController() -> UIViewController {
            switch self {
            case .textRoles: return TextRolesViewController()
            case .controls: return ControlsViewController()
            case .groupedList: return GroupedListViewController(style: .insetGrouped)
            }
        }
    }

    static let textStyles: [(String, UIFont.TextStyle)] = [
        ("largeTitle", .largeTitle), ("title1", .title1), ("title2", .title2), ("title3", .title3),
        ("headline", .headline), ("body", .body), ("callout", .callout), ("subheadline", .subheadline),
        ("footnote", .footnote), ("caption1", .caption1), ("caption2", .caption2),
    ]
}

@MainActor
final class TextRolesViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        for (name, style) in HostRender.textStyles {
            let label = UILabel()
            label.text = "Shinphony \(name) 終端"
            label.font = .preferredFont(forTextStyle: style)
            label.adjustsFontForContentSizeCategory = true
            label.textColor = .label
            label.numberOfLines = 0
            label.accessibilityIdentifier = "text.\(name)"
            stack.addArrangedSubview(label)
        }
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
        ])
    }
}

@MainActor
final class ControlsViewController: UIViewController {
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let title = UILabel()
        title.text = "Notifications"
        title.font = .preferredFont(forTextStyle: .body)
        title.adjustsFontForContentSizeCategory = true
        title.accessibilityIdentifier = "control.switchLabel"
        // review-lint: allow NR01 reference view renders the system switch to compare host and simulator
        let toggle = UISwitch()
        toggle.isOn = true
        toggle.accessibilityIdentifier = "control.switch"
        let row = UIStackView(arrangedSubviews: [title, toggle])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 12

        var filled = UIButton.Configuration.filled()
        filled.title = "Connect"
        let primary = UIButton(configuration: filled)
        primary.accessibilityIdentifier = "control.filledButton"
        let plain = UIButton(type: .system)
        plain.setTitle("Cancel", for: .normal)
        plain.titleLabel?.font = .preferredFont(forTextStyle: .body)
        plain.titleLabel?.adjustsFontForContentSizeCategory = true
        plain.accessibilityIdentifier = "control.systemButton"

        let stack = UIStackView(arrangedSubviews: [row, primary, plain])
        stack.axis = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
        ])
    }
}

@MainActor
final class GroupedListViewController: UITableViewController {
    private let sections: [(String, [String])] = [
        ("Servers", ["mini.local", "build-box", "rex"]),
        ("Settings", ["Appearance", "Keyboard", "Notifications"]),
    ]

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        tableView.accessibilityIdentifier = "list.table"
    }

    override func numberOfSections(in tableView: UITableView) -> Int { sections.count }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        sections[section].1.count
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        sections[section].0
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "row", for: indexPath)
        var content = cell.defaultContentConfiguration()
        content.text = sections[indexPath.section].1[indexPath.row]
        content.secondaryText = indexPath.section == 0 ? "ssh" : nil
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = "list.row.\(indexPath.section).\(indexPath.row)"
        return cell
    }
}
#endif
