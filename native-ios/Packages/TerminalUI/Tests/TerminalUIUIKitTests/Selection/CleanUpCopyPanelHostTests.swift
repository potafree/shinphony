#if canImport(UIKit)
import ImageIO
import TerminalUI
import UIKit
import UniformTypeIdentifiers
import XCTest

@MainActor
final class CleanUpCopyPanelHostTests: XCTestCase {
    func testCleanUpCopyPanelRendersInBothThemesWithoutAIEntry() throws {
        for theme in [UIUserInterfaceStyle.light, UIUserInterfaceStyle.dark] {
            let controller = CleanUpCopyPanelViewController(source: "> hello\n> world\n>\n> https://example.com/ii-infr\nas-mono/pull/444")
            controller.traitOverrides.userInterfaceStyle = theme
            controller.loadViewIfNeeded()
            controller.updateTraitsIfNeeded()
            controller.view.frame = CGRect(x: 0, y: 0, width: 393, height: 852)
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            let identifiers = Self.identifiers(in: controller.view)
            XCTAssertTrue(identifiers.contains("cleanCopy.joinSwitch"))
            XCTAssertTrue(identifiers.contains("cleanCopy.quotesSwitch"))
            XCTAssertTrue(identifiers.contains("cleanCopy.linksSwitch"))
            XCTAssertTrue(identifiers.contains("cleanCopy.preview"))
            XCTAssertEqual(controller.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "cleanCopy.copyButton")
            XCTAssertFalse(identifiers.contains("cleanCopy.aiButton"))
            let labels = Self.labels(in: controller.view)
            XCTAssertFalse(labels.contains { $0.contains("OpenAI") || $0.contains("API key") })
            if let directory = ProcessInfo.processInfo.environment["HOSTRENDER_OUT"], !directory.isEmpty {
                let name = theme == .dark ? "nr17-cleanup-panel-dark" : "nr17-cleanup-panel-light"
                try Self.writePNG(of: controller.view, size: controller.view.bounds.size, name: name, directory: directory, traits: controller.traitCollection)
            }
        }
    }

    private static func identifiers(in view: UIView) -> Set<String> {
        var result: Set<String> = []
        if let identifier = view.accessibilityIdentifier, !identifier.isEmpty { result.insert(identifier) }
        for subview in view.subviews { result.formUnion(identifiers(in: subview)) }
        return result
    }

    private static func labels(in view: UIView) -> [String] {
        var result: [String] = []
        if let label = (view as? UILabel)?.text { result.append(label) }
        if let title = (view as? UIButton)?.title(for: .normal) { result.append(title) }
        for subview in view.subviews { result.append(contentsOf: labels(in: subview)) }
        return result
    }

    private static func writePNG(of view: UIView, size: CGSize, name: String, directory: String, traits: UITraitCollection) throws {
        let format = UIGraphicsImageRendererFormat(for: traits)
        format.scale = 2
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            traits.performAsCurrent {
                (view.backgroundColor ?? .systemBackground).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                view.layer.render(in: context.cgContext)
            }
        }
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(name).appendingPathExtension("png")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil),
              let cgImage = image.cgImage else { throw XCTSkip("render failed") }
        CGImageDestinationAddImage(destination, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
    }
}
#endif
