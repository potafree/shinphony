import Foundation
#if canImport(UIKit)
import HostRender
import Inventory
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

@MainActor
final class NeedsYouCapsuleRenderTests: XCTestCase {

    func testNameFirstCapsuleRenders() throws {
        guard let output = HostRender.outputDirectory else { return }
        for (fixture, title, agent) in [("primary", "Project", "codex"), ("manual", "Pi — 研发", "pi"), ("address", "peer/t4", "agy")] {
            let item = entry("a", agent: agent, title: title, message: "Which branch?")
            for appearance in HostRender.Theme.allCases {
                let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
                for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                    let vc = NeedsYouCapsuleViewController(theme: theme)
                    vc.show(.init(pending: [item]), animated: false)
                    vc.view.backgroundColor = theme.canvas.uiColor
                    let data = try HostRender.png(of: vc, size: CGSize(width: 393, height: 420), theme: appearance, contentSizeCategory: category)
                    try HostRender.write(data, name: "pr2-capsule-\(fixture)-\(appearance.rawValue)-\(type)", to: output)
                }
            }
        }
    }


    private static let now = Date(timeIntervalSince1970: 1_763_250_000)

    private func entry(_ id: String, agent: String? = "claude", title: String = "fix tap routing", message: String? = "Which branch should I merge into?", sinceOffset: TimeInterval = 0) -> AgentEntry {
        AgentEntry(
            conversation: AgentConversation(id: id, title: title, mux: "hc", directory: "/Users/me/repos/Shinphony", agent: agent, state: .question, stateSource: .hook, since: Self.now.addingTimeInterval(sinceOffset), message: message),
            hostId: "s1", hostName: "Mac mini"
        )
    }

    /// A home/terminal page stand-in: a top bar, some list rows below, and the
    /// capsule layer pinned under the bar with the announcement already shown.
    private func makeScene(theme: ShinTheme, announcement: NeedsYouAnnouncement) -> UIViewController {
        let container = UIViewController()
        container.view.backgroundColor = theme.canvas.uiColor

        let topBar = UIView()
        topBar.backgroundColor = theme.frame.uiColor
        topBar.translatesAutoresizingMaskIntoConstraints = false
        topBar.accessibilityIdentifier = "render.topbar"
        let title = UILabel()
        title.text = "Shinphony"
        title.font = ShinTypography.font(for: .pageTitle, category: .large)
        title.textColor = theme.text.uiColor
        title.translatesAutoresizingMaskIntoConstraints = false
        topBar.addSubview(title)

        let capsule = NeedsYouCapsuleViewController(theme: theme)
        container.addChild(capsule)
        capsule.view.translatesAutoresizingMaskIntoConstraints = false
        container.view.addSubview(topBar)
        container.view.addSubview(capsule.view)
        capsule.didMove(toParent: container)

        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 12
        rows.translatesAutoresizingMaskIntoConstraints = false
        for text in ["Alpha deploy — working", "Beta build — done", "Gamma logs — working"] {
            let label = UILabel()
            label.text = text
            label.font = ShinTypography.font(for: .body, category: .large)
            label.textColor = theme.textSecondary.uiColor
            rows.addArrangedSubview(label)
        }
        container.view.addSubview(rows)

        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 16),
            title.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
            topBar.topAnchor.constraint(equalTo: container.view.topAnchor),
            topBar.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            topBar.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            topBar.heightAnchor.constraint(equalToConstant: 64),
            capsule.view.topAnchor.constraint(equalTo: topBar.bottomAnchor),
            capsule.view.leadingAnchor.constraint(equalTo: container.view.leadingAnchor),
            capsule.view.trailingAnchor.constraint(equalTo: container.view.trailingAnchor),
            capsule.view.heightAnchor.constraint(equalToConstant: 84),
            rows.topAnchor.constraint(equalTo: capsule.view.bottomAnchor, constant: 24),
            rows.leadingAnchor.constraint(equalTo: container.view.leadingAnchor, constant: 16),
            rows.trailingAnchor.constraint(equalTo: container.view.trailingAnchor, constant: -16),
        ])
        capsule.show(announcement, animated: false)
        return container
    }

    func testHcPresentationRenders() throws {
        guard let directory = HostRender.outputDirectory else { return }
        let item = entry("c_a", message: "<hc from='t7 review' reach='later'>Which branch?</hc>")
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            for (name, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                let capsule = NeedsYouCapsuleViewController(theme: theme)
                capsule.show(NeedsYouAnnouncement(pending: [item]), animated: false)
                capsule.view.backgroundColor = theme.canvas.uiColor
                let capsuleImage = try HostRender.png(of: capsule, size: CGSize(width: 393, height: 260),
                                                       theme: appearance, contentSizeCategory: category)
                try HostRender.write(capsuleImage, name: "pr2b-capsule-\(appearance.rawValue)-\(name)", to: directory)
                let home = HomeListViewController(theme: theme)
                home.apply(HomeListInput(entries: [item], now: Self.now))
                let homeImage = try HostRender.png(of: home, size: HostRender.Device.iPhone.size,
                                                   theme: appearance, contentSizeCategory: category)
                try HostRender.write(homeImage, name: "pr2b-home-needs-you-\(appearance.rawValue)-\(name)", to: directory)
            }
        }
    }

    func testPixelsFarOutsideCapsuleEqualCanvasDarkAndLight() throws {
        for (theme, hostTheme) in [(ShinTheme.shinphonyDark, HostRender.Theme.dark), (ShinTheme.solarizedLight, HostRender.Theme.light)] {
            let size = HostRender.Device.iPhone.size
            let scene = makeScene(theme: theme, announcement: NeedsYouAnnouncement(pending: [entry("c_a", sinceOffset: 60)]))
            let data = try HostRender.png(of: scene, size: size, theme: hostTheme, contentSizeCategory: .large)
            guard let image = UIImage(data: data), let cgImage = image.cgImage else {
                XCTFail("render did not decode")
                return
            }
            let scale = Double(cgImage.width) / Double(size.width)
            let capsuleFrame = try XCTUnwrap(HostRender.geometry(of: scene.view)["needsYou.capsule"]?.frame)
            let points: [CGPoint] = [
                CGPoint(x: 8, y: size.height * 0.75),
                CGPoint(x: size.width - 8, y: size.height - 8),
                CGPoint(x: 8, y: size.height - 8),
                CGPoint(x: 6, y: capsuleFrame.midY),
                CGPoint(x: 6, y: capsuleFrame.minY + 2),
                CGPoint(x: capsuleFrame.minX + 2, y: size.height - 8),
                CGPoint(x: size.width - 6, y: capsuleFrame.maxY - 2),
            ]
            for point in points {
                let pixel = try XCTUnwrap(Self.pixel(in: cgImage, at: point, scale: scale))
                XCTAssertTrue(Self.close(pixel, theme.canvas), "\(theme.isDark ? "dark" : "light") at \(point): got \(pixel), canvas \(theme.canvas)")
            }
        }
    }

    private static func pixel(in cgImage: CGImage, at point: CGPoint, scale: Double) -> (Double, Double, Double)? {
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBufferPointer { buffer -> (Double, Double, Double)? in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            let xPx = Int(Double(point.x) * scale)
            let yPx = Int(Double(point.y) * scale)
            guard xPx >= 0, xPx < width, yPx >= 0, yPx < height else { return nil }
            let index = yPx * width * 4 + xPx * 4
            return (Double(buffer[index]) / 255, Double(buffer[index + 1]) / 255, Double(buffer[index + 2]) / 255)
        }
    }

    private static func close(_ pixel: (Double, Double, Double), _ color: ShinColor) -> Bool {
        abs(pixel.0 - color.red) <= 0.02 && abs(pixel.1 - color.green) <= 0.02 && abs(pixel.2 - color.blue) <= 0.02
    }

    func testHostRendersCapsule10Combinations() throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .shinphonyDark, .dark),
            ("light", .solarizedLight, .light)
        ]
        let single = NeedsYouAnnouncement(pending: [entry("c_a", sinceOffset: 60)])
        let multiple = NeedsYouAnnouncement(pending: [
            entry("c_a", sinceOffset: 120),
            entry("c_b", agent: "pi", title: "review the diff", message: "Ready when you are.", sinceOffset: 30),
        ])
        let longTitle = NeedsYouAnnouncement(pending: [entry("c_long", title: "refactor the tap routing and the session registry cleanup", message: "This needs a decision before I continue with the rollout plan for the next milestone.", sinceOffset: 60)])
        var written = 0
        func render(_ name: String, _ vc: UIViewController, _ size: CGSize, _ hostTheme: HostRender.Theme) throws {
            let data = try HostRender.png(of: vc, size: size, theme: hostTheme, contentSizeCategory: .large)
            XCTAssertGreaterThan(data.count, 3000, name)
            if let directory = HostRender.outputDirectory { try HostRender.write(data, name: name, to: directory); written += 1 }
        }
        for (themeName, theme, hostTheme) in themes {
            try render("nr47-capsule-single-iphone-\(themeName)", makeScene(theme: theme, announcement: single), HostRender.Device.iPhone.size, hostTheme)
            try render("nr47-capsule-multiple-iphone-\(themeName)", makeScene(theme: theme, announcement: multiple), HostRender.Device.iPhone.size, hostTheme)
            try render("nr47-capsule-single-ipad-\(themeName)", makeScene(theme: theme, announcement: single), HostRender.Device.iPad.size, hostTheme)
            try render("nr47-capsule-multiple-ipad-\(themeName)", makeScene(theme: theme, announcement: multiple), HostRender.Device.iPad.size, hostTheme)
            try render("nr47-capsule-longtitle-iphone-\(themeName)", makeScene(theme: theme, announcement: longTitle), HostRender.Device.iPhone.size, hostTheme)
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 10) }
    }
}
#endif
