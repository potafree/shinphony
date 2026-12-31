import Foundation
#if canImport(UIKit)
import HostRender
@testable import NotifyUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class R5bNotifyUIKitTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MainActor.assumeIsolated {
            NotifyStyle.glassEnvironmentOverride = ShinGlassEnvironment(
                glassAvailable: false, reduceTransparency: false, increaseContrast: false)
        }
    }

    override func tearDown() {
        MainActor.assumeIsolated { NotifyStyle.glassEnvironmentOverride = nil }
        super.tearDown()
    }
    private func findViews(in root: UIView, identifier: String) -> [UIView] {
        var found: [UIView] = []
        if root.accessibilityIdentifier == identifier { found.append(root) }
        for subview in root.subviews { found += findViews(in: subview, identifier: identifier) }
        return found
    }

    private func findView(in root: UIView, identifier: String) -> UIView? {
        findViews(in: root, identifier: identifier).first
    }

    private func allViews(in root: UIView) -> [UIView] {
        [root] + root.subviews.flatMap { allViews(in: $0) }
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: vc)
        nav.modalPresentationStyle = .formSheet
        return nav
    }

    func testQuestionPanelUsesGroupedStyleSingleNavPrimaryAndCentredWidthOnIPad() throws {
        let vc = QuestionPanelViewController(
            theme: .appDark,
            question: TaskQuestion(text: "Which mailbox should the report go to?", options: ["Work", "Personal"]),
            contextText: "Codex · term",
            target: "tmux: work", eventId: "event-42",
            availability: { .answerable }, onSend: { _, _ in })
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: HostRender.Device.iPad.size, theme: .dark)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()

        XCTAssertEqual(vc.tableView.style, .insetGrouped)
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.title, "Send")
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.style, .plain)
        let primary = allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent)
        XCTAssertEqual(primary.count, 0, "the nav bar Send is the single primary action")
        XCTAssertLessThanOrEqual(vc.tableView.frame.width, 640.5)
        XCTAssertEqual(vc.tableView.frame.midX, HostRender.Device.iPad.size.width / 2, accuracy: 1.5)
    }

    func testPermissionPromptCardHasCentredSymbolTitle2BodyAndOnePrimary() throws {
        var allowed = 0
        var later = 0
        let vc = NotificationPermissionPromptViewController(
            theme: .appDark, onAllow: { allowed += 1 }, onLater: { later += 1 })
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .dark)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()

        let symbol = try XCTUnwrap(findView(in: vc.view, identifier: "notify-permission.symbol") as? UIImageView)
        let title = try XCTUnwrap(findView(in: vc.view, identifier: "notify-permission.title") as? UILabel)
        XCTAssertEqual(title.font.pointSize, ShinTypography.font(for: .title2, category: .large).pointSize, accuracy: 0.5)
        XCTAssertEqual(title.textAlignment, .center)
        XCTAssertEqual(symbol.convert(symbol.bounds, to: vc.view).midX, vc.view.bounds.midX, accuracy: 2)
        let allow = try XCTUnwrap(findView(in: vc.view, identifier: "notify-permission.allow") as? ShinGlassButton)
        let laterButton = try XCTUnwrap(findView(in: vc.view, identifier: "notify-permission.later") as? ShinGlassButton)
        XCTAssertTrue(allow.prominent)
        XCTAssertFalse(laterButton.prominent)
        XCTAssertEqual(allViews(in: vc.view).compactMap { $0 as? ShinGlassButton }.filter(\.prominent).count, 1)
        allow.tapForTesting()
        laterButton.tapForTesting()
        XCTAssertEqual(allowed, 1)
        XCTAssertEqual(later, 1)
    }

    func testR5bNotifyRendersMatrix() throws {
        var written = 0
        let devices: [(String, CGSize)] = [
            ("iphone", HostRender.Device.iPhone.size),
            ("ipad-landscape", CGSize(width: 1366, height: 1024)),
            ("ipad-portrait", CGSize(width: 834, height: 1194)),
        ]
        let styles: [(String, ShinTheme, HostRender.Theme)] = [
            ("appLight", .appLight, .light),
            ("appDark", .appDark, .dark),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        func render(
            _ name: String, themeStyle: (String, ShinTheme, HostRender.Theme),
            category: (String, UIContentSizeCategory), device: (String, CGSize),
            make: (ShinTheme) -> UIViewController
        ) throws {
            let (styleName, theme, hostTheme) = themeStyle
            let (categoryName, contentCategory) = category
            let (deviceName, size) = device
            let nav = hostedNav(make(theme))
            _ = HostRender.host(nav, size: size, theme: hostTheme, contentSizeCategory: contentCategory)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            let png = try HostRender.png(of: nav, size: size, theme: hostTheme, contentSizeCategory: contentCategory)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "r5b-\(name)-\(deviceName)-\(styleName)-\(categoryName)", to: directory)
                written += 1
            }
        }
        for device in devices {
            for style in styles {
                for category in categories {
                    try render("question", themeStyle: style, category: category, device: device) { theme in
                        QuestionPanelViewController(
                            theme: theme,
                            question: TaskQuestion(
                                text: "Which mailbox should the report go to?",
                                options: ["Work", "Personal"]),
                            contextText: "Codex · term", target: "tmux: work",
                            eventId: "event-42", availability: { .answerable }, onSend: { _, _ in })
                    }
                    try render("permission", themeStyle: style, category: category, device: device) { theme in
                        NotificationPermissionPromptViewController(theme: theme, onAllow: {}, onLater: {})
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil {
            XCTAssertEqual(written, 2 * 3 * 2 * 2)
        }
    }
}
#endif
