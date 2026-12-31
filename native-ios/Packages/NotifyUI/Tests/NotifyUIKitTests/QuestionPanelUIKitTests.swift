import Foundation
#if canImport(UIKit)
import HostRender
import NotifyUI
import ShinDesign
import UIKit
import XCTest

@MainActor
final class QuestionPanelUIKitTests: XCTestCase {

    func testNameFirstQuestionRenders() throws {
        guard let output = HostRender.outputDirectory else { return }
        for (fixture, title, harness) in [("primary", "Project", "Codex"), ("manual", "Pi — 研发", "Pi"), ("address", "peer/t4", "Antigravity")] {
            for appearance in HostRender.Theme.allCases {
                let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
                for (type, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge), ("ax5", .accessibilityExtraExtraExtraLarge)] {
                    let vc = QuestionPanelViewController(theme: theme, question: .init(text: "Continue with this branch?", options: ["Yes", "No"]),
                        contextText: fixture == "manual" ? title : title + " · " + harness, target: title, eventId: "event", availability: { .answerable }, onSend: { _, _ in })
                    let nav = UINavigationController(rootViewController: vc)
                    vc.traitOverrides.preferredContentSizeCategory = category
                    _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                    nav.beginAppearanceTransition(true, animated: false)
                    nav.endAppearanceTransition()
                    vc.updateTraitsIfNeeded()
                    nav.view.layoutIfNeeded()
                    let data = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                    try HostRender.write(data, name: "pr2-question-\(fixture)-\(appearance.rawValue)-\(type)", to: output)
                    if category == .accessibilityExtraExtraExtraLarge {
                        vc.tableView.layoutIfNeeded()
                        vc.tableView.setContentOffset(CGPoint(x: 0, y: max(0, vc.tableView.contentSize.height - vc.tableView.bounds.height)), animated: false)
                        let scrolled = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: appearance, contentSizeCategory: category)
                        try HostRender.write(scrolled, name: "pr2-question-\(fixture)-\(appearance.rawValue)-\(type)-scrolled", to: output)
                    }
                }
            }
        }
    }



    func testPrimaryFirstAndRenameCannotRetargetAnswer() {
        var sent: [String] = []
        let vc = panel(question: .init(text: "Continue?", options: ["Yes"]), availability: { .answerable },
                       onSend: { id, _ in sent.append(id) })
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.updateLabels(contextText: "Project · Codex", target: "Project")
        XCTAssertEqual(vc.contextText, "Project · Codex")
        XCTAssertEqual(vc.target, "Project")
        vc.activateOption(0)
        vc.updateLabels(contextText: "Renamed · Codex", target: "Renamed")
        vc.activateOption(0)
        XCTAssertEqual(sent, ["event-42"])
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

    private func findCell(in root: UIView, identifier: String) -> UITableViewCell? {
        findView(in: root, identifier: identifier) as? UITableViewCell
    }

    private func listConfig(_ cell: UITableViewCell) throws -> UIListContentConfiguration {
        try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
    }

    private func panel(
        question: TaskQuestion,
        availability: @escaping () -> QuestionAvailability,
        onSend: @escaping (String, TaskQuestionAnswer) -> Void,
        onConnect: (() -> Void)? = nil
    ) -> QuestionPanelViewController {
        QuestionPanelViewController(
            theme: .shinphonyDark,
            question: question,
            contextText: "Codex · term",
            target: "tmux: work",
            eventId: "event-42",
            availability: availability,
            onSend: onSend,
            onConnect: onConnect)
    }

    private func hostedNav(_ vc: UIViewController) -> UINavigationController {
        let nav = UINavigationController(rootViewController: UIViewController())
        nav.navigationBar.prefersLargeTitles = true
        nav.pushViewController(vc, animated: false)
        return nav
    }

    func testOptionAnswerSentOnceWithEventId() throws {
        var sent: [(String, TaskQuestionAnswer)] = []
        let vc = panel(
            question: TaskQuestion(text: "Continue?", options: ["Yes", "No"]),
            availability: { .answerable },
            onSend: { sent.append(($0, $1)) })
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        let cell = try XCTUnwrap(findCell(in: vc.view, identifier: "question.option.1"))
        XCTAssertEqual(try listConfig(cell).text, "2. No")
        XCTAssertEqual(try listConfig(cell).textProperties.color, ShinTheme.shinphonyDark.accent.uiColor)

        vc.activateOption(1)
        vc.activateOption(1)
        XCTAssertEqual(sent.count, 1, "an answer is sent once")
        XCTAssertEqual(sent.first?.0, "event-42")
        XCTAssertEqual(sent.first?.1, .option(1))
    }

    func testTextAnswerSentOnceWithEventId() throws {
        var sent: [(String, TaskQuestionAnswer)] = []
        let q = TaskQuestion(text: "When?", options: [])
        let vc = panel(question: q, availability: { .answerable }, onSend: { sent.append(($0, $1)) })
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        // Send lives in the nav bar, disabled while the text is empty.
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.title, "Send")
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.style, .plain)
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.isEnabled, false)
        XCTAssertNil(findCell(in: vc.view, identifier: "question.send-cell"), "no Send row in the table")

        let input = try XCTUnwrap(findView(in: vc.view, identifier: "question.text.input") as? UITextView)
        input.text = "  Later  "
        vc.refreshBarButtons()
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.isEnabled, true)
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.style, .done)
        vc.activateSend()
        vc.activateSend()
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.0, "event-42")
        XCTAssertEqual(sent.first?.1, .text("Later"))
    }

    func testCancelBarButtonLeavesWithoutSending() {
        var cancels = 0
        var sent = 0
        let vc = QuestionPanelViewController(
            theme: .shinphonyDark,
            question: TaskQuestion(text: "Continue?", options: ["Yes"]),
            contextText: nil, target: "tmux: work", eventId: "event-42",
            availability: { .answerable },
            onSend: { _, _ in sent += 1 },
            onCancel: { cancels += 1 })
        XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.title, "Cancel")
        XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.style, .plain)
        vc.activateCancel()
        XCTAssertEqual(cancels, 1)
        XCTAssertEqual(sent, 0)
    }

    func testElsewhereIsReadOnly() throws {
        var sent: [(String, TaskQuestionAnswer)] = []
        let vc = panel(
            question: TaskQuestion(text: "Continue?", options: ["Yes", "No"]),
            availability: { .elsewhere },
            onSend: { sent.append(($0, $1)) })
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        vc.activateOption(0)
        XCTAssertEqual(sent.count, 0)
        let cell = try XCTUnwrap(findCell(in: vc.view, identifier: "question.option.0"))
        XCTAssertEqual(try listConfig(cell).text, "1. Yes")
        XCTAssertNotEqual(try listConfig(cell).textProperties.color, ShinTheme.shinphonyDark.accent.uiColor)
        XCTAssertNil(findView(in: vc.view, identifier: "question.text.input"))
        XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.isEnabled, false)
        let footer = try XCTUnwrap(findView(in: vc.view, identifier: "question.footer") as? UILabel)
        XCTAssertEqual(footer.text, "Answer it in the terminal.")
    }

    func testPanelFollowsAvailabilityLive() throws {
        var availability: QuestionAvailability = .connecting
        var connects = 0
        let vc = panel(
            question: TaskQuestion(text: "Continue?", options: ["Yes", "No"]),
            availability: { availability },
            onSend: { _, _ in },
            onConnect: { connects += 1 })
        _ = HostRender.host(hostedNav(vc), size: HostRender.Device.iPhone.size, theme: .dark)
        vc.view.layoutIfNeeded()

        var status = try XCTUnwrap(findView(in: vc.view, identifier: "question.status") as? UILabel)
        XCTAssertEqual(status.text, "Reconnecting to tmux: work…")
        let disabled = try XCTUnwrap(findCell(in: vc.view, identifier: "question.option.0"))
        XCTAssertNotEqual(try listConfig(disabled).textProperties.color, ShinTheme.shinphonyDark.accent.uiColor)

        availability = .unlock
        vc.refreshAvailability()
        vc.view.layoutIfNeeded()
        status = try XCTUnwrap(findView(in: vc.view, identifier: "question.status") as? UILabel)
        XCTAssertEqual(status.text, "Unlock to answer.")
        vc.activateConnect()
        XCTAssertEqual(connects, 1)

        availability = .answerable
        vc.refreshAvailability()
        vc.view.layoutIfNeeded()
        let enabled = try XCTUnwrap(findCell(in: vc.view, identifier: "question.option.1"))
        XCTAssertEqual(try listConfig(enabled).textProperties.color, ShinTheme.shinphonyDark.accent.uiColor)
        let footer = try XCTUnwrap(findView(in: vc.view, identifier: "question.footer") as? UILabel)
        XCTAssertEqual(footer.text, "Your answer is typed into tmux: work.")
    }

    func testQuestionAndContextWrapAt320ptAndAX3() throws {
        let longQuestion = "A very long question that keeps going and going about which mailbox the agent should use for the report"
        let vc = panel(
            question: TaskQuestion(text: longQuestion, options: ["Use the work mailbox", "Use the personal mailbox"]),
            availability: { .answerable },
            onSend: { _, _ in })
        vc.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let nav = hostedNav(vc)
        _ = HostRender.host(nav, size: CGSize(width: 320, height: 2400), theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        vc.updateTraitsIfNeeded()
        // Through the render path: traits apply under performAsCurrent and
        // the cells configure at AX3, as in the exported PNG.
        _ = try HostRender.png(of: nav, size: CGSize(width: 320, height: 2400), theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        vc.updateTraitsIfNeeded()
        nav.view.layoutIfNeeded()

        for id in ["question.option.0", "question.option.1"] {
            let cell = try XCTUnwrap(findCell(in: vc.view, identifier: id))
            XCTAssertGreaterThanOrEqual(cell.bounds.height, 44, id)
            XCTAssertLessThanOrEqual(cell.frame.maxX, 320, id)
        }
        XCTAssertFalse(vc.view.hasAmbiguousLayout)

        // The answer input and its placeholder scale with Dynamic Type.
        let input = try XCTUnwrap(findView(in: vc.view, identifier: "question.text.input") as? UITextView)
        XCTAssertGreaterThan(input.font?.pointSize ?? 0, 28, "AX3 body role, not a fixed small font")
        let placeholder = try XCTUnwrap(findView(in: vc.view, identifier: "question.text.placeholder") as? UILabel)
        XCTAssertEqual(placeholder.text, "Type an answer")
        XCTAssertGreaterThan(placeholder.font.pointSize, 28)
    }

    /// R6 (#699), DESIGN D3 grouped page: App Light = surface-raised page with borderless white cards.
    func testAppLightQuestionPanelIsAGroupedPageWithBorderlessCards() throws {
        let theme = ShinTheme.appLight
        let vc = QuestionPanelViewController(
            theme: theme, question: TaskQuestion(text: "Ship it?", options: ["Yes", "No"]), contextText: "Codex · term",
            target: "tmux: work", eventId: "event-42", availability: { .answerable }, onSend: { _, _ in })
        let nav = UINavigationController(rootViewController: vc)
        _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: .light)
        nav.view.layoutIfNeeded()
        let table = try XCTUnwrap(findView(in: vc.view, identifier: "question.table") as? UITableView)
        XCTAssertEqual(table.backgroundColor, theme.surfaceRaised.uiColor)
        XCTAssertEqual(vc.view.backgroundColor, theme.surfaceRaised.uiColor)
        XCTAssertFalse(table.visibleCells.isEmpty)
        for cell in table.visibleCells {
            let background = try XCTUnwrap(cell.backgroundConfiguration, "listGroupedCell")
            XCTAssertEqual(background.backgroundColor, theme.raised.uiColor)
            XCTAssertEqual(background.strokeWidth, 0)
            XCTAssertEqual(cell.backgroundView?.layer.borderWidth ?? 0, 0)
        }
    }

    func testQuestionPanelsRenderInSheetNavigation() throws {
        var written = 0
        func render(
            _ name: String, _ q: TaskQuestion, _ theme: ShinTheme,
            _ style: HostRender.Theme, availability: QuestionAvailability = .answerable
        ) throws {
            let vc = QuestionPanelViewController(
                theme: theme, question: q, contextText: "Codex · term",
                target: "tmux: work", eventId: "event-42",
                availability: { availability }, onSend: { _, _ in })
            // The sheet as presented: root of its own navigation controller,
            // so the Cancel / title / Send bar is part of the scene.
            let nav = UINavigationController(rootViewController: vc)
            XCTAssertEqual(vc.navigationItem.leftBarButtonItem?.title, "Cancel", name)
            XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.title, "Send", name)
            XCTAssertEqual(vc.navigationItem.rightBarButtonItem?.style, .plain, name)
            _ = HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: style)
            nav.beginAppearanceTransition(true, animated: false)
            nav.endAppearanceTransition()
            nav.view.layoutIfNeeded()
            XCTAssertFalse(vc.view.hasAmbiguousLayout, name)
            XCTAssertEqual(vc.title, "Question", name)
            let png = try HostRender.png(of: nav, size: HostRender.Device.iPhone.size, theme: style, contentSizeCategory: .large)
            XCTAssertGreaterThan(png.count, 1000, name)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(png, name: "question-\(name)", to: directory)
            }
            written += 1
        }
        let choices = TaskQuestion(text: "手机上有哪个视频平台的会员？", options: ["有会员", "没有会员"])
        let freeText = TaskQuestion(text: "Which mailbox should the report go to?", options: [])
        try render("choices-dark", choices, .shinphonyDark, .dark)
        try render("choices-light", choices, .solarizedLight, .light)
        try render("text-dark", freeText, .shinphonyDark, .dark)
        try render("text-light", freeText, .solarizedLight, .light)

        let tall = panel(
            question: TaskQuestion(
                text: "A very long question that keeps going and going about which mailbox the agent should use for the report",
                options: ["Use the work mailbox", "Use the personal mailbox"]),
            availability: { .answerable }, onSend: { _, _ in })
        let nav = hostedNav(tall)
        _ = HostRender.host(nav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
        let png = try HostRender.png(of: nav, size: CGSize(width: 320, height: 1600), theme: .dark, contentSizeCategory: .accessibilityExtraExtraExtraLarge)
        XCTAssertGreaterThan(png.count, 1000)
        if let directory = HostRender.outputDirectory {
            try HostRender.write(png, name: "question-320-ax3-dark", to: directory)
        }
        written += 1
        XCTAssertEqual(written, 5)
    }
}
#endif
