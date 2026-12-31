#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import OnboardingUI

/// F3a round 2 (#763, review-round-01): the connected sheet's answers are real, visible buttons at every size.
@MainActor
final class F3Round2UIKitTests: XCTestCase {
    private let opaque = ShinGlassEnvironment(glassAvailable: false, reduceTransparency: false, increaseContrast: false)

    private func views<T: UIView>(_ type: T.Type, in root: UIView) -> [T] {
        root.subviews.flatMap { view in ((view as? T).map { [$0] } ?? []) + views(type, in: view) }
    }

    /// The colour of one point of a host render.
    private func pixel(_ data: Data, at point: CGPoint) throws -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let scale = CGFloat(image.width) / HostRender.Device.iPhone.size.width
        context.draw(image, in: CGRect(
            x: -point.x * scale, y: -(CGFloat(image.height) - point.y * scale - 1),
            width: CGFloat(image.width), height: CGFloat(image.height)))
        return (CGFloat(bytes[0]) / 255, CGFloat(bytes[1]) / 255, CGFloat(bytes[2]) / 255)
    }

    private func components(_ color: UIColor, dark: Bool) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light)).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (r, g, b)
    }

    /// Review round 1: "Turn on task notifications" was invisible in the render. The button is the system's
    /// prominent glass on a glass host, which `layer.render` cannot draw; the app's button is fine. With the
    /// opaque fallback (what a device without glass shows) the render carries the filled accent button.
    func testConnectedSheetPrimaryIsDrawnWithTheOpaqueFallback() throws {
        let saved = PairingPageSupport.glassEnvironment
        defer { PairingPageSupport.glassEnvironment = saved }

        PairingPageSupport.glassEnvironment = nil
        let live = ConnectedSheetViewController(theme: .appDark, primary: .turnOnNotifications, liveActivities: true) { _ in }
        live.loadViewIfNeeded()
        let liveButton = try XCTUnwrap(live.buttons["notifications"] as? ShinGlassButton)
        XCTAssertEqual(
            liveButton.rendering, ShinGlassEnvironment.current.usesGlass ? .systemProminentGlass : .opaqueFilled,
            "the running environment decides: system prominent glass where there is glass")

        PairingPageSupport.glassEnvironment = opaque
        for (theme, render, dark) in [(ShinTheme.appDark, HostRender.Theme.dark, true), (ShinTheme.appLight, HostRender.Theme.light, false)] {
            let sheet = ConnectedSheetViewController(theme: theme, primary: .turnOnNotifications, liveActivities: true) { _ in }
            let data = try HostRender.png(of: sheet, size: HostRender.Device.iPhone.size, theme: render)
            let button = try XCTUnwrap(sheet.buttons["notifications"] as? ShinGlassButton)
            XCTAssertEqual(button.rendering, .opaqueFilled, "the connected sheet follows the package's glass seam")
            let frame = button.convert(button.bounds, to: sheet.view)
            XCTAssertGreaterThanOrEqual(frame.height, 44)
            let got = try pixel(data, at: CGPoint(x: frame.minX + 14, y: frame.midY))
            let want = components(theme.accent.uiColor, dark: dark)
            let message = "dark=\(dark) frame=\(frame) got=\(got) want=\(want)"
            XCTAssertEqual(got.r, want.r, accuracy: 0.06, message)
            XCTAssertEqual(got.g, want.g, accuracy: 0.06, message)
            XCTAssertEqual(got.b, want.b, accuracy: 0.06, message)
        }
    }

    /// Review round 1: at AX3 the rows pushed both buttons off the bottom. They sit below the scrolling rows now.
    func testConnectedSheetAnswersStayOnScreenAtAX3() throws {
        let saved = PairingPageSupport.glassEnvironment
        defer { PairingPageSupport.glassEnvironment = saved }
        PairingPageSupport.glassEnvironment = opaque
        for size in [HostRender.Device.iPhone.size, CGSize(width: 393, height: 426)] { // large and medium detent
            let sheet = ConnectedSheetViewController(theme: .appLight, primary: .turnOnNotifications, liveActivities: true) { _ in }
            HostRender.host(sheet, size: size, theme: .light, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
            for key in ["notifications", "later"] {
                let button = try XCTUnwrap(sheet.buttons[key])
                let frame = button.convert(button.bounds, to: sheet.view)
                XCTAssertTrue(sheet.view.bounds.contains(frame), "\(key) \(frame) in \(sheet.view.bounds)")
                XCTAssertFalse(button.superview is UIScrollView || button.superview?.superview is UIScrollView || button.superview?.superview?.superview is UIScrollView,
                               "\(key) does not scroll away")
            }
        }
    }

    /// Review round 1: the row symbols stayed 20 pt at AX3 beside 40 pt titles.
    func testConnectedSheetSymbolsFollowDynamicType() throws {
        func sides(_ category: UIContentSizeCategory) -> [CGFloat] {
            let sheet = ConnectedSheetViewController(theme: .appLight, primary: .done, liveActivities: true) { _ in }
            HostRender.host(sheet, size: HostRender.Device.iPhone.size, theme: .light, contentSizeCategory: category)
            return views(StartSymbolView.self, in: sheet.view).map(\.bounds.width)
        }
        let regular = sides(.large)
        let large = sides(.accessibilityExtraExtraExtraLarge)
        XCTAssertEqual(regular, [20, 20, 20])
        XCTAssertEqual(large.count, 3)
        for side in large { XCTAssertGreaterThanOrEqual(side, 36, "symbols grow with the row title: \(large)") }
    }
}
#endif
