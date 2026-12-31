import Foundation
#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import HomeUI

/// F3b round 2 (#764, review-round-01): the Start button in renders, and no mid-word break at AX3.
@MainActor
final class F3bRound2UIKitTests: XCTestCase {
    static let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func panel(theme: ShinTheme, glass: ShinGlassEnvironment?) -> NewSessionViewController {
        let probe = NewSessionProbe(
            supportedKinds: [.herdr, .rex, .tmux],
            herdrSpaces: [HerdrSpace(id: "sp1", name: "proj", live: 1), HerdrSpace(id: "sp2", name: "notes", live: 1)],
            tmuxSessions: ["main"])
        let model = NewSessionModel(probe: probe, operationId: "0123456789abcdef0123456789abcdef",
                                    nowMillis: { 1_763_250_000_000 })
        return NewSessionViewController(theme: theme, model: model, creator: FakeNewSessionCreator(), computerName: "Mac mini",
                                        glassEnvironment: glass)
    }

    private func pixel(_ data: Data, at point: CGPoint, width: CGFloat) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let scale = CGFloat(image.width) / width
        context.draw(image, in: CGRect(
            x: -point.x * scale, y: -(CGFloat(image.height) - point.y * scale - 1),
            width: CGFloat(image.width), height: CGFloat(image.height)))
        return (CGFloat(bytes[0]) / 255, CGFloat(bytes[1]) / 255, CGFloat(bytes[2]) / 255)
    }

    /// Review round 1: "Start" was invisible in the render. With the running environment the button is the
    /// system's prominent glass, which `layer.render` cannot draw; the F3b render test did not pass the opaque
    /// fallback (R3bRenderTests does). With the fallback the render carries the filled accent button.
    func testStartIsDrawnWithTheOpaqueFallback() throws {
        let live = panel(theme: .appDark, glass: nil)
        XCTAssertEqual(live.startButton.rendering, ShinGlassEnvironment.current.usesGlass ? .systemProminentGlass : .opaqueFilled)
        let size = CGSize(width: 393, height: 852)
        for theme in [ShinTheme.appDark, .appLight] {
            let vc = panel(theme: theme, glass: Self.opaque)
            let data = try HostRender.png(of: vc, size: size, theme: theme.isDark ? .dark : .light)
            XCTAssertEqual(vc.startButton.rendering, .opaqueFilled)
            XCTAssertTrue(vc.startButton.isEnabled)
            let frame = vc.startButton.convert(vc.startButton.bounds, to: vc.view)
            XCTAssertTrue(vc.view.bounds.contains(frame), "\(frame)")
            let got = try pixel(data, at: CGPoint(x: frame.minX + 14, y: frame.midY), width: size.width)
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            theme.accent.uiColor.resolvedColor(with: UITraitCollection(userInterfaceStyle: theme.isDark ? .dark : .light))
                .getRed(&r, green: &g, blue: &b, alpha: &a)
            let message = "dark=\(theme.isDark) frame=\(frame) got=\(got) want=\((r, g, b))"
            XCTAssertEqual(got.r, r, accuracy: 0.06, message)
            XCTAssertEqual(got.g, g, accuracy: 0.06, message)
            XCTAssertEqual(got.b, b, accuracy: 0.06, message)
        }
    }

    /// Review round 1: at AX3 the Space value read "New spac / e". Words stay whole; only the folder path (one
    /// long token) may break anywhere.
    func testValuesWrapByWordAtAX3() throws {
        let vc = panel(theme: .appLight, glass: Self.opaque)
        HostRender.host(vc, size: CGSize(width: 393, height: 1600), theme: .light, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        vc.tableView.layoutIfNeeded()
        func mode(_ id: String) throws -> NSLineBreakMode {
            let cell = try XCTUnwrap(vc.tableView.visibleCells.first { $0.accessibilityIdentifier == id }, id)
            let content = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration, id)
            return content.secondaryTextProperties.lineBreakMode
        }
        XCTAssertEqual(try mode("newSession.space"), .byWordWrapping)
        XCTAssertEqual(try mode("newSession.computer"), .byWordWrapping)
        XCTAssertEqual(try mode("newSession.folder"), .byCharWrapping)
        // "New space" fits on lines without splitting a word: no line of the value label holds a lone fragment.
        let cell = try XCTUnwrap(vc.tableView.visibleCells.first { $0.accessibilityIdentifier == "newSession.space" })
        let labels = Self.labels(in: cell.contentView).filter { $0.text == vc.model.herdrChoiceTitle }
        let label = try XCTUnwrap(labels.first)
        XCTAssertEqual(label.lineBreakMode, .byWordWrapping)
        let longest = vc.model.herdrChoiceTitle.split(separator: " ").map { word in
            (String(word) as NSString).size(withAttributes: [.font: label.font as Any]).width
        }.max() ?? 0
        XCTAssertGreaterThanOrEqual(label.bounds.width, floor(longest), "the longest word fits one line")
    }

    private static func labels(in view: UIView) -> [UILabel] {
        view.subviews.flatMap { (($0 as? UILabel).map { [$0] } ?? []) + labels(in: $0) }
    }
}
#endif
