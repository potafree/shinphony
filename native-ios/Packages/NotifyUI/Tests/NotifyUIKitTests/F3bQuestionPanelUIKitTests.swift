import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest
@testable import NotifyUI

/// Wave F3b (#753, A11①): the question sheet draws the system separators between an answer's rows, makes a
/// tappable choice look tappable in the monochrome palette (600 weight + a trailing arrow), lets the free-text
/// answer grow with what is typed, stays above the keyboard and keeps Cancel / Send on screen while it scrolls.
@MainActor
final class F3bQuestionPanelUIKitTests: XCTestCase {
    private func find(_ root: UIView, _ identifier: String) -> UIView? {
        if root.accessibilityIdentifier == identifier { return root }
        for subview in root.subviews { if let found = find(subview, identifier) { return found } }
        return nil
    }

    private func panel(
        options: [String] = ["Yes, rebase onto main", "No"], availability: QuestionAvailability = .answerable,
        theme: ShinTheme = .appDark, category: UIContentSizeCategory = .large
    ) -> QuestionPanelViewController {
        let vc = QuestionPanelViewController(
            theme: theme, question: TaskQuestion(text: "Continue?", options: options),
            contextText: "Codex · term", target: "tmux: work", eventId: "event-42",
            availability: { availability }, onSend: { _, _ in })
        let nav = UINavigationController(rootViewController: vc)
        HostRender.host(nav, size: HostRender.Device.iPhone.size, theme: theme.isDark ? .dark : .light,
                        contentSizeCategory: category)
        nav.view.layoutIfNeeded()
        vc.tableView.layoutIfNeeded()
        return vc
    }

    func testRowsAreSeparatedByTheSystemHairline() {
        for theme in [ShinTheme.appDark, ShinTheme.appLight] {
            let vc = panel(theme: theme)
            XCTAssertEqual(vc.tableView.separatorStyle, .singleLine)
            XCTAssertEqual(vc.tableView.separatorColor, theme.hairline.uiColor)
        }
    }

    func testAnAnswerableChoiceLooksTappable() throws {
        let vc = panel()
        let cell = try XCTUnwrap(find(vc.view, "question.option.0") as? UITableViewCell)
        let config = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
        let body = ShinTypography.font(for: .body, category: .large)
        let weight = (config.textProperties.font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat
        XCTAssertEqual(config.textProperties.font.pointSize, body.pointSize)
        XCTAssertEqual(try XCTUnwrap(weight), UIFont.Weight.semibold.rawValue, accuracy: 0.05, "D3: a text action is app-text at 600")
        let arrow = try XCTUnwrap(cell.accessoryView as? UIImageView, "a trailing arrow says the row sends at once")
        XCTAssertEqual(arrow.accessibilityIdentifier, "question.option.arrow")
        XCTAssertEqual(arrow.tintColor, ShinTheme.appDark.textSecondary.uiColor)
        XCTAssertGreaterThanOrEqual(cell.bounds.height, 44)
    }

    func testAChoiceThatCannotBeSentLooksLikeText() throws {
        for availability in [QuestionAvailability.elsewhere, .connecting] {
            let vc = panel(availability: availability)
            let cell = try XCTUnwrap(find(vc.view, "question.option.0") as? UITableViewCell)
            let config = try XCTUnwrap(cell.contentConfiguration as? UIListContentConfiguration)
            let weight = (config.textProperties.font.fontDescriptor.object(forKey: .traits) as? [UIFontDescriptor.TraitKey: Any])?[.weight] as? CGFloat
            XCTAssertEqual(weight ?? 0, UIFont.Weight.regular.rawValue, accuracy: 0.05)
            XCTAssertNil(cell.accessoryView)
        }
    }

    func testTheAnswerFieldGrowsWithWhatIsTyped() throws {
        let vc = panel()
        let input = try XCTUnwrap(find(vc.view, "question.text.input") as? UITextView)
        let cell = try XCTUnwrap(find(vc.view, "question.input-cell") as? UITableViewCell)
        let before = cell.frame.height
        XCTAssertFalse(input.isScrollEnabled)
        input.text = (1...6).map { "line \($0) of a longer answer" }.joined(separator: "\n")
        vc.textViewDidChange(input)
        vc.tableView.layoutIfNeeded()
        let grown = try XCTUnwrap(find(vc.view, "question.input-cell") as? UITableViewCell)
        XCTAssertTrue(input.isDescendant(of: grown), "the same text view stays in place (the keyboard is not dismissed)")
        XCTAssertGreaterThan(grown.frame.height, before + 60)
        let lineHeight = try XCTUnwrap(input.font).lineHeight
        XCTAssertGreaterThanOrEqual(input.frame.height, lineHeight * 6)
    }

    func testTheListMakesRoomForTheKeyboardAndTheBarNeverMinimizes() {
        let vc = panel()
        XCTAssertEqual(vc.tableView.contentInset.bottom, 0)
        let table = vc.tableView.convert(vc.tableView.bounds, to: nil)
        let keyboard = CGRect(x: 0, y: table.maxY - 300, width: table.width, height: 400)
        NotificationCenter.default.post(
            name: UIResponder.keyboardWillChangeFrameNotification, object: nil,
            userInfo: [UIResponder.keyboardFrameEndUserInfoKey: NSValue(cgRect: keyboard)])
        XCTAssertEqual(vc.tableView.contentInset.bottom, 300, accuracy: 1, "the list's last rows scroll above the keyboard")
        XCTAssertEqual(vc.tableView.verticalScrollIndicatorInsets.bottom, 300, accuracy: 1)
        NotificationCenter.default.post(name: UIResponder.keyboardWillHideNotification, object: nil)
        XCTAssertEqual(vc.tableView.contentInset.bottom, 0)
        XCTAssertTrue(vc.navigationItem.shinBarNeverMinimizes, "Cancel and Send stay on screen")
        XCTAssertEqual(vc.tableView.keyboardDismissMode, .interactive)
    }

    func testF3bQuestionPanelRenders() throws {
        let cases: [(String, [String], QuestionAvailability)] = [
            ("choices", ["Yes, rebase onto main", "No, keep the branch as it is", "Ask me again later"], .answerable),
            ("elsewhere", ["Yes", "No"], .elsewhere),
            ("reconnect", ["Yes", "No"], .reconnect),
        ]
        var written = 0
        for (name, options, availability) in cases {
            for (device, size) in [("iphone", HostRender.Device.iPhone.size), ("ipad", CGSize(width: 704, height: 760))] {
                for (themeName, theme) in [("light", ShinTheme.appLight), ("dark", ShinTheme.appDark)] {
                    for (sizeName, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraExtraExtraLarge)] {
                        let vc = QuestionPanelViewController(
                            theme: theme,
                            question: TaskQuestion(text: "Rebase onto main before I continue with the change?", options: options),
                            contextText: "Claude · Fix login redirect", target: "Fix login redirect", eventId: "e",
                            availability: { availability }, onSend: { _, _ in }, onConnect: {})
                        let nav = UINavigationController(rootViewController: vc)
                        let data = try HostRender.png(of: nav, size: size, theme: theme.isDark ? .dark : .light,
                                                      contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 3000)
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(data, name: "f3b-question-\(name)-\(device)-\(themeName)-\(sizeName)", to: directory)
                            written += 1
                        }
                    }
                }
            }
        }
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 24) }
    }
}
#endif
