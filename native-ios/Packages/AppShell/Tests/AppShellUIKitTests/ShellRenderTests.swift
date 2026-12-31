#if canImport(UIKit)
import AppShell
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ShellRenderTests: XCTestCase {
    func testEmptyShellRendersOnPhoneAndPadInBothThemes() throws {
        let cases: [(HostRender.Device, ShellContainer)] = [(.iPhone, .navigationStack), (.iPad, .splitView)]
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark), ("light", .appLight, .light),
        ]
        var written = 0
        for (device, container) in cases {
            for (name, theme, style) in themes {
                let root = ShellFixtures.root(container, theme: theme)
                let png = try HostRender.png(of: root, size: device.size, theme: style)
                XCTAssertGreaterThan(png.count, 1000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(png, name: "shell-empty-\(device.name)-\(name)", to: directory)
                }
                written += 1
            }
        }
        XCTAssertEqual(written, 4)
    }

    func testTerminalPageRendersItsOwnTopBarInBothThemes() throws {
        for (name, theme, style) in [("dark", ShinTheme.appDark, HostRender.Theme.dark),
                                     ("light", .appLight, .light)] {
            let root = ShellFixtures.root(.navigationStack, theme: theme)
            HostRender.host(root, size: HostRender.Device.iPhone.size, theme: style)
            root.showTerminal(UIViewController(), title: "api — hc", animated: false)
            let png = try HostRender.png(of: root, size: HostRender.Device.iPhone.size, theme: style)
            XCTAssertGreaterThan(png.count, 1000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "shell-terminal-page-iphone-\(name)", to: directory)
            }
        }
    }

    /// A stand-in for the App's Home list (the real Home is composed in the App target): an inset-grouped list with
    /// the Home bar items, so the shell bar (system appearance, R1b) is reviewable in both App appearances.
    private final class HomeStandIn: UITableViewController {
        let theme: ShinTheme
        init(theme: ShinTheme) {
            self.theme = theme
            super.init(style: .insetGrouped)
            title = "Shinphony"
        }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            tableView.backgroundColor = theme.canvas.uiColor
            tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
            let settings = UIBarButtonItem(image: UIImage(systemName: "gearshape"))
            settings.accessibilityLabel = "Settings"
            let add = UIBarButtonItem(systemItem: .add)
            add.accessibilityLabel = "Add"
            navigationItem.leadingItemGroups = [ShellBarItems.group([settings], priority: .standard)]
            navigationItem.trailingItemGroups = [ShellBarItems.group([add], priority: .high)]
        }
        override func numberOfSections(in tableView: UITableView) -> Int { 2 }
        override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { section == 0 ? 2 : 3 }
        override func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
            let header = UITableViewHeaderFooterView()
            var content = UIListContentConfiguration.groupedHeader()
            content.text = section == 0 ? "Continue Working" : "Mac mini"
            content.textProperties.color = theme.textSecondary.uiColor
            header.contentConfiguration = content
            return header
        }
        override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
            var content = UIListContentConfiguration.subtitleCell()
            content.text = ["api", "web", "docs", "infra", "notes"][indexPath.row + indexPath.section * 2]
            content.textProperties.font = ShinTypography.font(for: .headline)
            content.textProperties.color = theme.text.uiColor
            content.secondaryText = "~/work · claude"
            content.secondaryTextProperties.font = ShinTypography.font(for: .monoMeta)
            content.secondaryTextProperties.color = theme.textSecondary.uiColor
            cell.contentConfiguration = content
            cell.backgroundColor = theme.raised.uiColor
            return cell
        }
    }

    /// R1b Tier A: the shell bar over a Home-like list, iPhone and iPad, App Light and App Dark.
    func testShellWithHomeListRendersInAppAppearances() throws {
        var written = 0
        for (device, container) in [(HostRender.Device.iPhone, ShellContainer.navigationStack), (.iPad, .splitView)] {
            for (name, theme) in [("app-light", ShinTheme.appLight), ("app-dark", .appDark)] {
                let root = ShellRootViewController(theme: theme, container: container, list: HomeStandIn(theme: theme))
                let style: HostRender.Theme = theme.isDark ? .dark : .light
                let png = try HostRender.png(of: root, size: device.size, theme: style)
                XCTAssertGreaterThan(png.count, 1000)
                if let directory = HostRender.outputDirectory {
                    try HostRender.write(png, name: "r1b-shell-home-\(device.name)-\(name)", to: directory)
                    written += 1
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 4) }
    }
}
#endif
