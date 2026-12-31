import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// R3b (#687) renders: the switcher and New session on iPhone (sheet, large detent) and iPad (centred panel / form
/// sheet over a dimmed page) × light/dark × default/AX3. Glass and the nav bar are not drawn by layer rendering
/// (pending B); Start uses the opaque fallback.
@MainActor
final class R3bRenderTests: XCTestCase {
    private static let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)
    private static let themes: [(String, ShinTheme, HostRender.Theme)] = [("light", .appLight, .light), ("dark", .appDark, .dark)]
    private static let categories: [(String, UIContentSizeCategory)] = [("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge)]

    /// The panel as presented: full screen on the phone, centred over a dimmed page on iPad.
    private func frame(_ content: UIViewController, theme: ShinTheme, device: String, panel: CGSize) -> (UIViewController, CGSize) {
        if device == "iphone" { return (content, CGSize(width: 393, height: 852)) }
        let size = CGSize(width: 1366, height: 1024)
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor
        let dim = UIView()
        dim.backgroundColor = UIColor.black.withAlphaComponent(theme.isDark ? 0.5 : 0.25)
        dim.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(dim)
        let card = UIView()
        card.layer.cornerRadius = CGFloat(ShinRadius.sheet)
        card.layer.cornerCurve = .continuous
        card.clipsToBounds = true
        card.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(card)
        container.addChild(content)
        content.view.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(content.view)
        content.didMove(toParent: container)
        NSLayoutConstraint.activate([
            dim.topAnchor.constraint(equalTo: container.view.topAnchor),
            dim.bottomAnchor.constraint(equalTo: container.view.bottomAnchor),
            dim.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            card.centerXAnchor.constraint(equalTo: container.view.centerXAnchor),
            card.centerYAnchor.constraint(equalTo: container.view.centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: panel.width),
            card.heightAnchor.constraint(equalToConstant: panel.height),
            content.view.topAnchor.constraint(equalTo: card.topAnchor),
            content.view.bottomAnchor.constraint(equalTo: card.bottomAnchor),
            content.view.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            content.view.trailingAnchor.constraint(equalTo: card.trailingAnchor),
        ])
        return (container, size)
    }

    private func write(_ root: UIViewController, size: CGSize, theme: HostRender.Theme, category: UIContentSizeCategory,
                       name: String) throws {
        HostRender.host(root, size: size, theme: theme, contentSizeCategory: category)
        root.view.layoutIfNeeded()
        let data = try HostRender.png(of: root, size: size, theme: theme, contentSizeCategory: category)
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory) }
    }

    func testSwitcherRenders() throws {
        for device in ["iphone", "ipad"] {
            for (themeName, theme, hostTheme) in Self.themes {
                for (label, category) in Self.categories {
                    let switcher = SessionSwitcherViewController(theme: theme, sessions: SwitcherR3bUIKitTests.sessions(), currentID: "fix")
                    let (root, size) = frame(switcher, theme: theme, device: device,
                                             panel: CGSize(width: SessionSwitcherViewController.panelWidth, height: 640))
                    try write(root, size: size, theme: hostTheme, category: category,
                              name: "r3b-switcher-\(device)-\(themeName)-\(label)")
                }
            }
        }
    }

    func testNewSessionRenders() throws {
        for device in ["iphone", "ipad"] {
            for (themeName, theme, hostTheme) in Self.themes {
                for (label, category) in Self.categories {
                    for window in [false, true] where !(window && (device == "ipad" || label == "ax3")) {
                        let probe = NewSessionProbe(supportedKinds: [.herdr, .rex, .tmux],
                                                    herdrSpaces: [HerdrSpace(id: "sp1", name: "shinphony", live: 2)],
                                                    tmuxSessions: ["main", "work"])
                        let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                                    nowMillis: { 1_763_250_000_000 })
                        model.folder = "~/code/web-app"
                        let panel = NewSessionViewController(theme: theme, model: model, creator: FakeNewSessionCreator(),
                                                             computerName: "Mac mini", glassEnvironment: Self.opaque)
                        panel.loadViewIfNeeded()
                        if window { panel.selectMode(newWindow: true) }
                        let (root, size) = frame(panel, theme: theme, device: device,
                                                 panel: CGSize(width: NewSessionViewController.formSheetWidth, height: NewSessionViewController.formSheetHeight))
                        try write(root, size: size, theme: hostTheme, category: category,
                                  name: "r3b-new-session\(window ? "-window" : "")-\(device)-\(themeName)-\(label)")
                    }
                }
            }
        }
    }
}
#endif
