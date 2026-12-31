#if canImport(UIKit)
import HostRender
import Sessions
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

@MainActor
final class HerdrPeekHcCardUIKitTests: XCTestCase {
    func testMixedAppendWhileReadingPreservesRangeAndFollow() {
        let card = HerdrPeekTranscriptCardView(theme: .appDark, glassEnvironment: nil)
        let raw = String(repeating: "plain line\n", count: 100)
        card.frame = CGRect(x: 0, y: 0, width: 320, height: 250)
        card.setTranscript(.init(text: raw, complete: true, how: "history", why: nil), reset: true)
        card.layoutIfNeeded()
        card.textView.setContentOffset(.zero, animated: false)
        card.refreshLatestButton()
        card.textView.selectedRange = NSRange(location: 2, length: 5)
        card.setTranscript(.init(text: raw + "<hc>New</hc>", complete: true, how: "history", why: nil), reset: false)
        XCTAssertEqual(card.textView.selectedRange, NSRange(location: 2, length: 5))
        XCTAssertEqual(card.textView.contentOffset.y, 0, accuracy: 1)
    }

    func testRawTranscriptRendersVerbatimWithoutReaderBarOrIncompleteFootnote() {
        let card = HerdrPeekTranscriptCardView(theme: .appDark, glassEnvironment: nil)
        let raw = "$ build\n<hc from='t7 review' reach='later'>All tests passed.</hc>\n"
        card.setTranscript(.init(text: raw, complete: false, how: "history", why: nil), reset: true)
        XCTAssertEqual(card.text, raw)
        XCTAssertNil(card.footnoteText, "raw-only card must never show incompleteSource footnote")
        XCTAssertTrue(card.allSubviews.compactMap { $0 as? UISegmentedControl }.isEmpty,
                      "raw-only card must not contain a Raw | Formatted segmented toggle")
        XCTAssertTrue(card.allSubviews.compactMap { $0 as? UIButton }.allSatisfy { $0.showsMenuAsPrimaryAction == false },
                      "raw-only card must not contain the formatted reader copy menu button")

        card.setTranscript(.init(text: raw, complete: false, how: "screen", why: "working"), reset: false)
        XCTAssertEqual(card.footnoteText, "Showing live screen")
    }

    func testRapidAppendResizeScrollAndSurrogateSelectionAreNonReentrantAndSafe() {
        let card = HerdrPeekTranscriptCardView(theme: .appDark, glassEnvironment: nil)
        card.frame = CGRect(x: 0, y: 0, width: 320, height: 260)
        var transcript = "中文🚀header\n" + String(repeating: "line 你好 🎉\n", count: 40)
        card.setTranscript(.init(text: transcript, complete: false, how: "history", why: nil), reset: true)
        card.layoutIfNeeded()

        // Put selection across emoji/CJK and then mid-surrogate before updates + width changes.
        let nsInitial = card.text as NSString
        let emojiRange = nsInitial.range(of: "🚀")
        XCTAssertNotEqual(emojiRange.location, NSNotFound)
        card.textView.selectedRange = emojiRange

        let widths: [CGFloat] = [200, 393, 160, 320, 260]
        for (idx, width) in widths.enumerated() {
            transcript += "\u{1b}[31m<hc from='t\(idx) review' reach='later'>step \(idx) 中文🚀</hc>\u{1b}]\n"
            card.setTranscript(.init(text: transcript, complete: false, how: "history", why: nil), reset: false)
            card.frame = CGRect(x: 0, y: 0, width: width, height: 260)
            card.setNeedsLayout()
            card.layoutIfNeeded()
            card.textView.setContentOffset(CGPoint(x: 0, y: CGFloat(idx * 30)), animated: false)
            card.scrollViewDidScroll(card.textView)
            let length = (card.text as NSString).length
            XCTAssertLessThanOrEqual(card.textView.selectedRange.location, length)
            XCTAssertLessThanOrEqual(card.textView.selectedRange.length, length - card.textView.selectedRange.location)
        }

        // Mid-surrogate selection followed by a transcript shrink must not crash or leave out-of-bounds range.
        let midSurrogate = NSRange(location: emojiRange.location + 1, length: 0)
        card.textView.selectedRange = midSurrogate
        card.setTranscript(.init(text: "A🚀B", complete: true, how: "history", why: nil), reset: false)
        card.layoutIfNeeded()
        let finalLength = (card.text as NSString).length
        XCTAssertLessThanOrEqual(card.textView.selectedRange.location, finalLength)
        XCTAssertLessThanOrEqual(card.textView.selectedRange.length, finalLength - card.textView.selectedRange.location)
        XCTAssertLessThanOrEqual(card.maxLayoutDepth, 1, "layoutSubviews must never re-enter itself")
        XCTAssertLessThanOrEqual(card.renderCallCount, widths.count + 2, "renderText must not loop on resize/scroll")
        XCTAssertEqual(card.text, "A🚀B")

        // Verify direct UTF-16 boundary & surrogate alignment helper.
        XCTAssertNil(HerdrPeekTranscriptCardView.clampedSelection(NSRange(location: NSNotFound, length: 0), in: "A🚀B"))
        XCTAssertNil(HerdrPeekTranscriptCardView.clampedSelection(NSRange(location: 10, length: 1), in: "A🚀B"))
        XCTAssertEqual(HerdrPeekTranscriptCardView.clampedSelection(NSRange(location: 2, length: 0), in: "A🚀B"),
                       NSRange(location: 1, length: 0))
        XCTAssertEqual(HerdrPeekTranscriptCardView.clampedSelection(NSRange(location: 2, length: 1), in: "A🚀B"),
                       NSRange(location: 1, length: 2))
        XCTAssertEqual(HerdrPeekTranscriptCardView.clampedSelection(NSRange(location: 4, length: 0), in: "A🚀B"),
                       NSRange(location: 4, length: 0))
        XCTAssertEqual(HerdrPeekTranscriptCardView.clampedSelection(NSRange(location: 0, length: 0), in: ""),
                       NSRange(location: 0, length: 0))
    }

    func testPeekRawCardRenderMatrix() throws {
        guard let directory = HostRender.outputDirectory else { return }
        for appearance in HostRender.Theme.allCases {
            let theme: ShinTheme = appearance == .dark ? .appDark : .appLight
            for (name, category) in [("default", UIContentSizeCategory.large), ("ax3", .accessibilityExtraLarge)] {
                let controller = UIViewController()
                controller.view.backgroundColor = theme.raised.uiColor
                let card = HerdrPeekTranscriptCardView(theme: theme, glassEnvironment: nil)
                controller.view.addSubview(card)
                NSLayoutConstraint.activate([
                    card.leadingAnchor.constraint(equalTo: controller.view.leadingAnchor, constant: 16),
                    card.trailingAnchor.constraint(equalTo: controller.view.trailingAnchor, constant: -16),
                    card.topAnchor.constraint(equalTo: controller.view.topAnchor, constant: 16),
                    card.bottomAnchor.constraint(equalTo: controller.view.bottomAnchor, constant: -16)
                ])
                card.setContentSizeCategory(category)
                card.setTranscript(.init(text: "$ build\n<hc from='t7 review' reach='later'>All tests passed.</hc>\n", complete: false, how: "history", why: nil), reset: true)
                let data = try HostRender.png(of: controller, size: CGSize(width: 393, height: 480), theme: appearance, contentSizeCategory: category)
                try HostRender.write(data, name: "fix-peek-raw-\(appearance.rawValue)-\(name)", to: directory)
            }
        }
    }
}
#endif
