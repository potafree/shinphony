#if canImport(UIKit)
import AppCore
import HostRender
import Sessions
import ShinDesign
import ShinModels
import UIKit
import XCTest
@testable import TerminalScreen

/// #913 PR 2 criteria 2 and 3 (spec §2.2, §2.3, §4.2, §4.4).
@MainActor
final class HerdrHelpersSheetUIKitTests: XCTestCase {
    private typealias F = HerdrHelpersFixtures
    private var retained: [UIViewController] = []

    private func host(_ controller: UIViewController, size: CGSize = HostRender.Device.iPhone.size,
                      theme: HostRender.Theme = .dark, category: UIContentSizeCategory = .large) {
        HostRender.host(controller, size: size, theme: theme, contentSizeCategory: category)
        PageFixtures.settle(controller.view)
        retained.append(controller)
    }

    private func titles(_ bar: HerdrHelperActionBarView) -> [String] {
        F.buttons(in: bar).compactMap { $0.configuration?.title }.filter { !$0.isEmpty }
    }

    func testBlockedWorkingDoneFinishedStatesSelectionAndJumpToLatest() throws {
        let scheduler = F.ManualScheduler()
        let sheet = F.controller(scheduler: scheduler)
        var selected: [String] = []
        var seen: [(String, Int)] = []
        var opened: [String] = []
        var newSessions: [String] = []
        sheet.onSelect = { selected.append($0) }
        sheet.onMarkSeen = { seen.append(($0, $1)) }
        sheet.onOpenTerminal = { opened.append($0.address) }
        sheet.onNewSessionInFolder = { newSessions.append($0.address) }
        host(sheet)

        // Strip: canonical order, grandchild right after its parent, older finished folded behind one chip.
        XCTAssertEqual(sheet.strip.chipAddresses, ["devbox/t76", "devbox/t6x", "devbox/t6y", "t36k", "t37a", "t3aa"])
        XCTAssertEqual(sheet.strip.finishedToggle.accessibilityLabel, "Finished (2)")
        XCTAssertFalse(sheet.strip.finishedToggle.isHidden)
        XCTAssertTrue(sheet.strip.chip(for: "devbox/t6y")?.titleText.hasPrefix("↳") ?? false, "grandchild lineage")
        for chip in sheet.strip.chips {
            XCTAssertGreaterThanOrEqual(chip.bounds.height, 44, chip.address)
            XCTAssertGreaterThanOrEqual(chip.bounds.width, 44, chip.address)
        }

        // Blocked first: Needs you · Permission, the status message, one prominent "Open Terminal to Respond".
        XCTAssertEqual(sheet.selectedAddress, "devbox/t76", "initial selection = first blocked helper")
        XCTAssertTrue(try XCTUnwrap(sheet.strip.chip(for: "devbox/t76")).isSelected)
        XCTAssertEqual(sheet.headerCard.statusText, "Needs you · Permission")
        XCTAssertEqual(sheet.headerCard.messageText, "trust this folder")
        XCTAssertTrue(sheet.headerCard.metaText.contains("devbox/t76"))
        XCTAssertTrue(sheet.headerCard.metaText.contains("on devbox"), "cross-machine helper names its machine")
        XCTAssertEqual(sheet.actionBar.primaryButton?.configuration?.title, "Open Terminal to Respond")
        XCTAssertEqual(sheet.actionBar.primaryButton?.prominent, true)
        XCTAssertEqual(sheet.actionBar.prominentCount, 1, "at most one prominent action")
        XCTAssertEqual(sheet.transcriptCard.footnoteText, "Showing live screen")
        XCTAssertFalse(sheet.transcriptCard.textView.isEditable)
        XCTAssertEqual(sheet.transcriptCard.textView.backgroundColor, ShinTheme.appDark.terminal.background.uiColor,
                       "content layer = opaque terminal surface, never glass")
        sheet.actionBar.primaryButton?.tapForTesting()
        XCTAssertEqual(opened, ["devbox/t76"])

        // Working: the cached transcript is on screen on frame 0 (no flash), the 200-col rule is clamped.
        sheet.select("t36k")
        XCTAssertEqual(selected.last, "t36k")
        XCTAssertEqual(sheet.selectedAddress, "t36k")
        XCTAssertTrue(sheet.transcriptCard.text.hasPrefix("$ swift test"), "cached transcript rendered at once")
        XCTAssertFalse(sheet.transcriptCard.isShowingPlaceholder)
        XCTAssertFalse(sheet.transcriptCard.text.contains(String(repeating: "─", count: 200)), "rule clamped")
        XCTAssertEqual(sheet.headerCard.statusText, "Working")
        XCTAssertEqual(sheet.actionBar.prominentCount, 0)
        XCTAssertTrue(titles(sheet.actionBar).contains("Open Terminal"))
        XCTAssertTrue(scheduler.pending.isEmpty, "no seen timer on a working helper")

        // ↓ Latest: only when scrolled more than 24 pt above the bottom; a tap returns to the bottom.
        PageFixtures.settle(sheet.view)
        let textView = sheet.transcriptCard.textView
        let bottom = max(0, textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom)
        XCTAssertGreaterThan(bottom, 100, "the long transcript scrolls")
        XCTAssertEqual(textView.contentOffset.y, bottom, accuracy: 1, "a new transcript follows the bottom")
        XCTAssertTrue(sheet.transcriptCard.latestButton.isHidden)
        textView.setContentOffset(CGPoint(x: 0, y: bottom - 20), animated: false)
        sheet.transcriptCard.refreshLatestButton()
        XCTAssertTrue(sheet.transcriptCard.latestButton.isHidden, "20 pt up: still at the bottom")
        textView.setContentOffset(CGPoint(x: 0, y: bottom - 120), animated: false)
        sheet.transcriptCard.refreshLatestButton()
        XCTAssertFalse(sheet.transcriptCard.latestButton.isHidden, "120 pt up: ↓ Latest")
        XCTAssertGreaterThanOrEqual(sheet.transcriptCard.latestButton.bounds.height, 44)
        // A new read while scrolled up keeps the reader's place.
        sheet.apply(read: HcReadResult(text: F.workingTranscript + "\nmore", complete: false, how: "stitched", why: nil),
                    for: "t36k")
        PageFixtures.settle(sheet.view)
        XCTAssertEqual(textView.contentOffset.y, bottom - 120, accuracy: 1, "scrolled-up reader is not yanked down")
        sheet.transcriptCard.latestButton.tapForTesting()
        PageFixtures.settle(sheet.view)
        let newBottom = max(0, textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom)
        XCTAssertEqual(textView.contentOffset.y, newBottom, accuracy: 1)
        XCTAssertTrue(sheet.transcriptCard.latestButton.isHidden)

        // Unread done: herdr.seen fires after 1.0 s of viewing; switching away first cancels it.
        sheet.select("devbox/t6x")
        XCTAssertEqual(sheet.headerCard.statusText, "Done")
        XCTAssertEqual(scheduler.pending.map(\.delay), [1.0])
        sheet.select("t37a")
        scheduler.fireAll()
        XCTAssertTrue(seen.isEmpty, "left before 1.0 s: not marked seen")
        sheet.select("devbox/t6x")
        XCTAssertEqual(scheduler.pending.map(\.delay), [1.0])
        scheduler.fireAll()
        XCTAssertEqual(seen.map(\.0), ["devbox/t6x"])
        XCTAssertEqual(seen.map(\.1), [2])
        XCTAssertTrue(titles(sheet.actionBar).contains("Open Terminal"))

        // Finished: no Open Terminal (attach is invalid), New Session in Folder + Copy Output instead.
        sheet.select("t3aa")
        XCTAssertEqual(sheet.headerCard.statusText, "Exited (0)")
        XCTAssertFalse(titles(sheet.actionBar).contains { $0.hasPrefix("Open Terminal") }, "\(titles(sheet.actionBar))")
        XCTAssertTrue(titles(sheet.actionBar).contains("New Session in Folder"))
        XCTAssertTrue(titles(sheet.actionBar).contains("Copy Output"))
        (F.buttons(in: sheet.actionBar).first { $0.configuration?.title == "New Session in Folder" } as? ShinButtonBase)?
            .tapForTesting()
        XCTAssertEqual(newSessions, ["t3aa"])
        var copied: [String] = []
        sheet.writeClipboard = { copied.append($0) }
        (F.buttons(in: sheet.actionBar).first { $0.configuration?.title == "Copy Output" } as? ShinButtonBase)?
            .tapForTesting()
        XCTAssertEqual(copied, ["Seeded 12 fixtures.\nExited (0)"])

        // Older finished expand in place; keyboard cycling wraps; ⌘1 jumps to the first chip.
        sheet.strip.finishedToggle.sendActions(for: .touchUpInside)
        XCTAssertEqual(sheet.strip.chipAddresses.count, 8)
        sheet.selectNext()
        XCTAssertEqual(sheet.selectedAddress, "t1aa")
        sheet.selectChip(at: 0)
        XCTAssertEqual(sheet.selectedAddress, "devbox/t76")
        sheet.selectPrevious()
        XCTAssertEqual(sheet.selectedAddress, "t1ab", "previous from the first wraps to the last")
        let inputs = (sheet.keyCommands ?? []).map { ($0.input ?? "", $0.modifierFlags) }
        XCTAssertTrue(inputs.contains { $0.0 == "]" && $0.1 == [.command, .shift] })
        XCTAssertTrue(inputs.contains { $0.0 == "1" && $0.1 == [.command] })
        XCTAssertTrue(inputs.contains { $0.0 == "r" && $0.1 == [.command] })

        // A selection that disappears from the next list falls back to the canonical order (poller parity).
        var smaller = F.terminals
        smaller.removeAll { $0.name == "t1ab" || $0.name == "t1aa" }
        sheet.apply(subtree: HerdrHelperSubtree.build(rootAddress: F.root, terminals: smaller, nowMs: F.nowMs),
                    list: F.list, reads: F.reads)
        XCTAssertEqual(sheet.selectedAddress, "devbox/t76")
    }

    /// Round 2 (Astra P1): at AX3 on a 393 × 852 sheet the header card is never clipped and the transcript keeps
    /// a usable height; the middle body scrolls instead of squeezing either card.
    func testAX3BodyScrollsWithoutClippingHeaderCardOrCrushingTranscript() throws {
        for (theme, hostTheme) in [(ShinTheme.appDark, HostRender.Theme.dark), (.appLight, .light)] {
            let sheet = F.controller(theme: theme)
            host(sheet, size: CGSize(width: 393, height: 852), theme: hostTheme, category: .accessibilityExtraLarge)
            let card = sheet.headerCard
            let fitting = card.systemLayoutSizeFitting(
                CGSize(width: card.bounds.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height
            XCTAssertGreaterThanOrEqual(card.bounds.height, fitting - 1, "header card clipped: \(card.bounds.height) < \(fitting)")
            XCTAssertGreaterThanOrEqual(sheet.transcriptCard.bounds.height, 120, "transcript crushed")
            XCTAssertGreaterThanOrEqual(sheet.transcriptCard.textView.bounds.height, 140, "output area crushed by the footnote")
            XCTContext.runActivity(named: "measured AX3 \(hostTheme): headerCard \(card.bounds.height) fitting \(fitting) "
                                   + "transcript \(sheet.transcriptCard.bounds.height) scroll \(scroll0(sheet))") { _ in }
            XCTAssertFalse(sheet.scrollEdgeHairline.isHidden, "content continues under the action bar: edge shown")
            for label in [card.nameLabel, card.statusLabel, card.metaLabel, card.messageLabel] where !label.isHidden {
                let need = label.sizeThatFits(CGSize(width: label.bounds.width, height: .greatestFiniteMagnitude)).height
                XCTAssertGreaterThanOrEqual(label.bounds.height, need - 1, label.text ?? "")
                XCTAssertLessThanOrEqual(label.convert(label.bounds, to: card).maxY, card.bounds.maxY + 0.5,
                                         "\(label.text ?? "") spills out of the card")
            }
            // The body scrolls between the strip and the action bar, which never overlaps it.
            let scroll = sheet.scrollView
            XCTAssertGreaterThan(scroll.contentSize.height, scroll.bounds.height, "AX3 body must scroll")
            XCTAssertLessThanOrEqual(scroll.frame.maxY, sheet.actionBar.frame.minY + 0.5)
            XCTAssertGreaterThanOrEqual(scroll.frame.minY, sheet.strip.frame.maxY - 0.5)
            // Scrolled to the end, the whole transcript card is reachable above the action bar.
            scroll.setContentOffset(CGPoint(x: 0, y: scroll.contentSize.height - scroll.bounds.height), animated: false)
            let transcript = sheet.transcriptCard.convert(sheet.transcriptCard.bounds, to: sheet.view)
            XCTAssertLessThanOrEqual(transcript.maxY, sheet.actionBar.frame.minY + 0.5)
            sheet.view.layoutIfNeeded()
            XCTAssertTrue(sheet.scrollEdgeHairline.isHidden, "scrolled to the end: no edge")
        }
        // Large: no scrolling, the transcript fills the rest of the sheet (0 regression).
        let large = F.controller()
        host(large)
        XCTAssertLessThanOrEqual(large.scrollView.contentSize.height, large.scrollView.bounds.height + 0.5)
        XCTAssertGreaterThan(large.transcriptCard.bounds.height, 300)
        XCTAssertTrue(large.scrollEdgeHairline.isHidden, "nothing under the action bar at Large")
    }

    private func scroll0(_ sheet: HerdrHelpersViewController) -> String {
        "\(sheet.scrollView.bounds.height)/\(sheet.scrollView.contentSize.height)"
    }

    func testDuoBookPosturePopoverClearsVerticalHingeAndPassesAccessibilityAudit() throws {
        // Pure geometry: Duo unfolded book posture 951 × 669, vertical fold 455.5..495.5, pill in the right pane.
        let fold = CGRect(x: 455.5, y: 0, width: 40, height: 669)
        let anchor = CGRect(x: 951 - 8 - 44 - 4 - 58 - 4 - 53, y: 4, width: 53, height: 44)
        let duo = HerdrHelpersPresentation.resolve(
            containerSize: CGSize(width: 951, height: 669), anchor: anchor, folds: [fold], compactWidth: false)
        guard case let .popover(frame) = duo else { return XCTFail("Duo unfolded: popover, got \(duo)") }
        XCTAssertEqual(frame.size, CGSize(width: 420, height: 560))
        XCTAssertGreaterThanOrEqual(frame.minX, 495.5, "right of the hinge")
        XCTAssertLessThanOrEqual(frame.maxX, 951)
        XCTAssertGreaterThanOrEqual(frame.minX - fold.maxX, 12, "≥ 12 pt clear of the fold")
        XCTAssertTrue(frame.intersection(fold).isNull, "0 intersection with 455.5..<495.5")
        XCTAssertLessThanOrEqual(frame.maxY, 669)

        let pad = HerdrHelpersPresentation.resolve(
            containerSize: CGSize(width: 1032, height: 1376), anchor: CGRect(x: 820, y: 30, width: 54, height: 44),
            folds: [], compactWidth: false)
        guard case let .popover(padFrame) = pad else { return XCTFail("iPad: popover, got \(pad)") }
        XCTAssertEqual(padFrame.size, CGSize(width: 460, height: 640))
        XCTAssertEqual(HerdrHelpersPresentation.resolve(
            containerSize: CGSize(width: 393, height: 852), anchor: anchor, folds: [], compactWidth: true), .sheet)

        // The page configures the real popover the same way: anchored to the pill, arrow up, margins off the fold.
        let container = UIViewController()
        let page = try PageFixtures.page(theme: .appDark, session: F.session(manager: .hc), tools: HelpersBarTools(),
                                         edges: .fixed(top: 0, bottom: 20))
        container.addChild(page)
        container.view.addSubview(page.view)
        page.view.frame = CGRect(x: 495.5, y: 0, width: 455.5, height: 669)
        page.didMove(toParent: container)
        host(container, size: CGSize(width: 951, height: 669))
        page.view.frame = CGRect(x: 495.5, y: 0, width: 455.5, height: 669)
        page.setHelpers(.parent(subtree: F.subtree))
        PageFixtures.settle(container.view)
        let sheet = F.controller()
        page.configureHelpersPresentation(sheet, folds: [fold])
        XCTAssertEqual(sheet.modalPresentationStyle, .popover)
        let popover = try XCTUnwrap(sheet.popoverPresentationController)
        XCTAssertTrue(popover.sourceView === page.topBar.helpersButton)
        XCTAssertEqual(popover.permittedArrowDirections, .up)
        XCTAssertGreaterThanOrEqual(popover.popoverLayoutMargins.left, 495.5 + 12)
        XCTAssertEqual(sheet.preferredContentSize, CGSize(width: 420, height: 560))

        let phone = try PageFixtures.page(theme: .appDark, session: F.session(manager: .hc), tools: HelpersBarTools())
        host(phone)
        let phoneSheet = F.controller()
        phone.configureHelpersPresentation(phoneSheet, folds: [])
        XCTAssertEqual(phoneSheet.modalPresentationStyle, .pageSheet)
        let detents = try XCTUnwrap(phoneSheet.sheetPresentationController).detents.map(\.identifier)
        XCTAssertEqual(detents, [.medium, .large])

        // AccessibilityAudit: 393×852, 460×640, 420×560 × App Light / App Dark × Large / AX3 = 12 clean runs.
        var runs = 0
        for size in [CGSize(width: 393, height: 852), CGSize(width: 460, height: 640), CGSize(width: 420, height: 560)] {
            for (theme, host) in [(ShinTheme.appDark, HostRender.Theme.dark), (ShinTheme.appLight, .light)] {
                for category in [UIContentSizeCategory.large, .accessibilityExtraLarge] {
                    let controller = F.controller(theme: theme)
                    let report = AccessibilityAudit.run(controller, screen: "herdr-helpers", size: size, theme: host,
                                                        category: category)
                    XCTAssertTrue(report.isClean, report.detail())
                    XCTAssertEqual(report.truncations, [], "\(size) \(category.rawValue)")
                    runs += 1
                    if category.isAccessibilityCategory {
                        XCTAssertEqual(controller.headerCard.titleStatusAxis, .vertical, "AX3 reflows the header row")
                        XCTAssertEqual(controller.actionBar.axis, .vertical, "AX3 stacks the actions")
                    }
                    retained.append(controller)
                }
            }
        }
        XCTAssertEqual(runs, 12)
    }
}
#endif
