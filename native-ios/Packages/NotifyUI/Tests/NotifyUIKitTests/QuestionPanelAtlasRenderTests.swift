#if canImport(UIKit)
import Foundation
import HostRender
import NotifyUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class QuestionPanelAtlasRenderTests: XCTestCase {
    func testMultipleQuestionsAndConnectingStatesDarkLightDefaultAX3() throws {
        let themes: [(String, ShinTheme, HostRender.Theme)] = [
            ("dark", .appDark, .dark),
            ("light", .appLight, .light),
        ]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large),
            ("ax3", .accessibilityExtraLarge),
        ]

        let multiQuestion = TaskQuestion(
            text: "2 questions",
            options: [],
            body: "1. Should release notes include breaking CLI flag removals?\n2. Migrate legacy ~/.shinphony/known_hosts automatically on launch?"
        )
        XCTAssertTrue(multiQuestion.multiple)

        for (tName, theme, hostTheme) in themes {
            for (cName, category) in categories {
                let vc = QuestionPanelViewController(
                    theme: theme,
                    question: multiQuestion,
                    contextText: "Production · release-bot · Connecting",
                    target: "prod/release-bot",
                    eventId: "atlas-evt-002",
                    availability: { .connecting },
                    onSend: { _, _ in }
                )
                let nav = UINavigationController(rootViewController: vc)
                vc.traitOverrides.preferredContentSizeCategory = category
                _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category)
                nav.beginAppearanceTransition(true, animated: false)
                nav.endAppearanceTransition()
                vc.updateTraitsIfNeeded()
                nav.view.layoutIfNeeded()

                let name = "atlas-notify-question-multiple-connecting-\(tName)-\(cName)"
                let data = try HostRender.png(
                    of: nav, size: HostRender.Device.iPhone.size, theme: hostTheme, contentSizeCategory: category
                )
                XCTAssertGreaterThan(data.count, 3000, name)
                if let dir = HostRender.outputDirectory {
                    try HostRender.write(data, name: name, to: dir)
                }
            }
        }
    }
}
#endif
