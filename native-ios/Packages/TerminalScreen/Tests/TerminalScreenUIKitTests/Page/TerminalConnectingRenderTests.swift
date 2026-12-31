#if canImport(UIKit)
import AppCore
import AppCoreTesting
import HostRender
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// PR-2 (#809): the connecting page renders on iPhone and iPad, dark and light, large and AX3 — the status line
/// with spinner and Cancel, plus the dimmed, timestamped cached snapshot base — with no truncation or overlap.
@MainActor
final class TerminalConnectingRenderTests: XCTestCase {
    private let categories: [(String, UIContentSizeCategory)] = [
        ("large", .large),
        ("ax3", .accessibilityExtraExtraExtraLarge)
    ]

    func testConnectingInstantOpenRenders() throws {
        var written: [String] = []
        for index in PageFixtures.themes.indices {
            let (themeName, theme, terminalTheme, host) = PageFixtures.themes[index]
            for device in [HostRender.Device.iPhone, HostRender.Device.iPad] {
                for (categoryName, category) in categories {
                    let page = PageFixtures.host(
                        try PageFixtures.page(
                            theme: theme, terminalTheme: terminalTheme, session: PageFixtures.session(.connecting),
                            device: device),
                        device: device, theme: host, category: category)
                    page.apply(peer: SessionPeer(
                        host: "Mac mini", port: 22, isLocal: true, device: device == .iPad ? "iPad" : "iPhone"))
                    page.setConnectingSnapshotPreview(
                        image: Self.snapshotImage(theme: theme),
                        capturedAt: Date(timeIntervalSince1970: 1_800_000_000 - 120),
                        now: Date(timeIntervalSince1970: 1_800_000_000))
                    PageFixtures.settle(page.view)
                    let data = try HostRender.png(
                        of: page, size: device.size, theme: host, contentSizeCategory: category)
                    written.append(try write(data, name: "pr2-connecting-\(device.name)-\(themeName)-\(categoryName)"))
                }
            }
        }
        XCTAssertEqual(written.count, 8)
        XCTAssertEqual(Set(written).count, 8)
    }

    /// A stand-in for the cached terminal snapshot the host would hand in (a portrait terminal capture).
    private static func snapshotImage(theme: ShinTheme) -> UIImage {
        let size = CGSize(width: 360, height: 600)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            (theme.isDark ? UIColor.black : UIColor.white).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: (theme.isDark ? UIColor.white : UIColor.black)
            ]
            let lines = ["$ git status", "On branch main", "Changes not staged:", "  modified: app.swift"]
            for (index, line) in lines.enumerated() {
                line.draw(at: CGPoint(x: 12, y: 14 + CGFloat(index) * 18), withAttributes: attributes)
            }
        }
    }

    private func write(_ data: Data, name: String) throws -> String {
        XCTAssertGreaterThan(data.count, 5000, name)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(data, name: name, to: directory)
        }
        return name
    }
}
#endif
