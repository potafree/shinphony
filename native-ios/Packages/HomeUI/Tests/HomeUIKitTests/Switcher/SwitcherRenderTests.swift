import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class SwitcherRenderTests: XCTestCase {

    func testNameFirstSwitcherRenders() throws {
        guard let output = HostRender.outputDirectory else { return }
        let rows = [
            SwitcherSession(id: "a", name: "Project", hostName: "Studio", isCurrent: true, agent: "Codex", address: "t1", disambiguator: "t1"),
            SwitcherSession(id: "b", name: "Project", hostName: "Studio", agent: "Codex", address: "t2", disambiguator: "t2"),
            SwitcherSession(id: "c", name: "Pi — 研发", hostName: "Studio", agent: "pi"),
            SwitcherSession(id: "d", name: "peer/t4", hostName: "Studio", agent: "agy")
        ]
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                let vc = SessionSwitcherViewController(theme: theme, sessions: rows, currentID: "a")
                let data = try HostRender.png(of: vc, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                try HostRender.write(data, name: "pr2-switcher-\(appearance.rawValue)-\(type)", to: output)
            }
        }
    }


    private static let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func entry(_ id: String, title: String, hostName: String = "Mac mini") -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(id: id, title: title, mux: "hc", group: AgentGroup(name: "shinphony"),
                                            directory: "/Users/me/repos/Shinphony", agent: "claude", state: .working, stateSource: .hook, since: Self.now.addingTimeInterval(-120)),
            hostId: "s1", hostName: hostName, asOf: Self.now.addingTimeInterval(-600)
        )
    }

    private func switcherSessions() -> [SwitcherSession] {
        [
            SwitcherSession(id: "a", name: "Alpha deploy", hostName: "Mac mini"),
            SwitcherSession(id: "b", name: "Beta build", hostName: "devbox"),
            SwitcherSession(id: "c", name: "Gamma logs", hostName: "Mac mini"),
            SwitcherSession(id: "d", name: "Delta shell", hostName: "studio")
        ]
    }

    private func makeSwitcher(theme: ShinTheme, query: String? = nil) -> SessionSwitcherViewController {
        let vc = SessionSwitcherViewController(theme: theme, sessions: switcherSessions(), currentID: "a")
        vc.loadViewIfNeeded()
        if let query { vc.applyFilter(query) }
        return vc
    }

    private func makeClosed(theme: ShinTheme) -> HomeListViewController {
        let vc = HomeListViewController(theme: theme)
        vc.apply(HomeListInput(entries: [entry("a", title: "Alpha deploy"), entry("b", title: "Beta build", hostName: "devbox"), entry("c", title: "Gamma logs")], now: Self.now))
        return vc
    }

    private func makeMenu(theme: ShinTheme) -> UIViewController {
        let switcher = makeSwitcher(theme: theme)
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        container.addChild(switcher)
        switcher.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(switcher.view)
        switcher.didMove(toParent: container)
        let panel = UIView()
        panel.backgroundColor = theme.raised.uiColor
        panel.layer.cornerRadius = ShinRadius.canvas
        panel.translatesAutoresizingMaskIntoConstraints = false
        panel.accessibilityIdentifier = "switcher.menu.panel"
        container.view.addSubview(panel)
        let stack = UIStackView()
        stack.axis = .vertical
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(stack)
        for action in switcher.contextMenuActions(forFilteredIndex: 0) {
            let label = UILabel()
            label.text = action.title
            label.font = ShinTypography.font(for: .body, category: .large)
            label.textColor = theme.text.uiColor
            stack.addArrangedSubview(label)
        }
        NSLayoutConstraint.activate([
            switcher.view.topAnchor.constraint(equalTo: container.view.topAnchor),
            switcher.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            switcher.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            switcher.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            panel.topAnchor.constraint(equalTo: container.view.safeAreaLayoutGuide.topAnchor, constant: 120),
            panel.leadingAnchor.constraint(equalTo: container.view.leadingAnchor, constant: 48),
            panel.widthAnchor.constraint(equalToConstant: 220),
            panel.heightAnchor.constraint(equalToConstant: 110),
            stack.topAnchor.constraint(equalTo: panel.topAnchor, constant: 16),
            stack.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -16),
            stack.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -16)
        ])
        return container
    }

    private func makeIPadColumn(theme: ShinTheme) -> UIViewController {
        let switcher = makeSwitcher(theme: theme)
        let container = UIViewController()
        container.view.backgroundColor = theme.frame.uiColor
        let pane = UILabel()
        pane.text = "Terminal\nAlpha deploy"
        pane.numberOfLines = 0
        pane.font = ShinTypography.font(for: .monoMeta, category: .large)
        pane.textColor = theme.text.uiColor
        pane.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(pane)
        container.addChild(switcher)
        switcher.view.translatesAutoresizingMaskIntoConstraints = false
        switcher.view.layer.borderWidth = 1
        switcher.view.layer.borderColor = theme.hairline.uiColor.cgColor
        container.view.addSubview(switcher.view)
        switcher.didMove(toParent: container)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: container.view.leadingAnchor, constant: 24),
            pane.topAnchor.constraint(equalTo: container.view.safeAreaLayoutGuide.topAnchor, constant: 24),
            pane.trailingAnchor.constraint(equalTo: switcher.view.leadingAnchor, constant: -24),
            switcher.view.topAnchor.constraint(equalTo: container.view.topAnchor),
            switcher.view.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            switcher.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            switcher.view.widthAnchor.constraint(equalToConstant: 380)
        ])
        return container
    }

    func testHostRendersSwitcher12Combinations() throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .shinphonyDark, .dark),
            ("light", .solarizedLight, .light)
        ]
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ size: CGSize, _ hostTheme: HostRender.Theme) throws {
            let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
        }
        for (themeName, theme, hostTheme) in themes {
            try render("nr46-switcher-closed-\(themeName)", makeClosed(theme: theme), HostRender.Device.iPhone.size, hostTheme)
            try render("nr46-switcher-open-\(themeName)", makeSwitcher(theme: theme), HostRender.Device.iPhone.size, hostTheme)
            try render("nr46-switcher-filtered-\(themeName)", makeSwitcher(theme: theme, query: "gamma"), HostRender.Device.iPhone.size, hostTheme)
            try render("nr46-switcher-empty-\(themeName)", makeSwitcher(theme: theme, query: "zzz"), HostRender.Device.iPhone.size, hostTheme)
            try render("nr46-switcher-menu-\(themeName)", makeMenu(theme: theme), HostRender.Device.iPhone.size, hostTheme)
            try render("nr46-switcher-ipad-column-\(themeName)", makeIPadColumn(theme: theme), HostRender.Device.iPad.size, hostTheme)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 12) }
    }
}
#endif
