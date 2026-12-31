import Foundation
#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import ShinL10n
import ShinMarkdown
import UIKit
import XCTest
@testable import FilesUI

// #967 PR 2: block-virtualized native Markdown renderer.

final class MarkdownUIKitBackend: FilePreviewBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var files: [String: Data] = [:]
    func seed(_ path: String, _ text: String) { lock.withLock { files[path] = Data(text.utf8) } }
    func credential() async throws -> String? { nil }
    func readBytes(path: String, secret: String?) async throws -> Data {
        guard let data = lock.withLock({ files[path] }) else { throw FilePreviewError.notFound(path) }
        return data
    }
    func writeText(path: String, content: String, secret: String?) async throws {}
    func createFile(path: String, secret: String?) async throws {}
}

enum MarkdownFixture {
    static let rich = """
    # Shinphony Markdown

    A paragraph with **bold**, *italic*, ***both***, ~~struck~~, `inline code` and a [link](https://shinphony.app/docs).
    Second line after a soft break.

    ## Checklist

    - [x] Parse with md4c
    - [ ] Render Mermaid diagrams
    - Plain bullet
      - Nested bullet
        1. Deep ordered item

    1. First step
    2. Second step

    > [!NOTE]
    > Callouts use the theme's semantic colours.

    > [!WARNING]
    > Mind the **gap**.

    > A plain quote with `code`.

    ```swift
    let greeting = "Hello"
    print(greeting) // a comment that is long enough to scroll horizontally inside the code block view
    ```

    ```mermaid
    graph TD
      A --> B
    ```

    | Feature | Status | Count |
    | :--- | :---: | ---: |
    | Tables | Done | 1 |
    | Alignment | **Yes** | 22 |

    ---

    ### Heading three

    Final paragraph.
    """

    static func large(kib: Int) -> String {
        var text = ""
        var section = 0
        while text.utf8.count < kib * 1024 {
            section += 1
            text += """
            ## Section \(section)

            Paragraph \(section) with **bold**, *italic*, `code` and a [link](https://example.com/\(section)).
            It spans a soft break and keeps going for a while to look like real prose in a README file.

            - [x] Done item \(section)
            - [ ] Open item \(section)
              - Nested \(section)

            > [!TIP]
            > Tip number \(section).

            ```swift
            let value\(section) = \(section)
            ```

            | Key | Value |
            | --- | ---: |
            | a\(section) | \(section) |

            ---


            """
        }
        return text
    }
}

@MainActor
final class MarkdownDocumentViewTests: XCTestCase {
    private func hostedDocument(
        _ markdown: String, theme: ShinTheme = .appLight, width: CGFloat = 393, height: CGFloat = 6000,
        category: UIContentSizeCategory = .large
    ) -> MarkdownDocumentView {
        #if targetEnvironment(macCatalyst)
        DynamicTypeEmulation.installIfNeeded()
        #endif
        let view = MarkdownDocumentView(theme: theme)
        view.frame = CGRect(x: 0, y: 0, width: width, height: height)
        view.traitOverrides.preferredContentSizeCategory = category
        view.apply(MarkdownParser.parse(markdown), category: category)
        view.layoutIfNeeded()
        view.collectionView.layoutIfNeeded()
        return view
    }

    private func cells<T: UICollectionViewCell>(_ type: T.Type, in view: MarkdownDocumentView) -> [T] {
        view.renderedCells().compactMap { $0 as? T }
    }

    private func all<T: UIView>(_ type: T.Type, in root: UIView) -> [T] {
        var found: [T] = []
        if let match = root as? T { found.append(match) }
        for child in root.subviews { found += all(type, in: child) }
        return found
    }

    private func settle(_ view: UIView) async {
        for _ in 0 ..< 5 {
            view.setNeedsLayout()
            view.layoutIfNeeded()
            await Task.yield()
        }
    }

    func testRendersAllSevenBlockFamilies() {
        let view = hostedDocument(MarkdownFixture.rich)
        XCTAssertGreaterThanOrEqual(view.blockCount, 14)
        XCTAssertEqual(view.renderedBlockCount, view.blockCount, "a 6000 pt viewport shows the whole fixture")
        XCTAssertEqual(cells(MarkdownHeadingCell.self, in: view).count, 3)
        XCTAssertGreaterThanOrEqual(cells(MarkdownParagraphCell.self, in: view).count, 2)
        XCTAssertGreaterThanOrEqual(cells(MarkdownListCell.self, in: view).count, 5, "one row per top-level item")
        XCTAssertEqual(cells(MarkdownQuoteCalloutCell.self, in: view).count, 3)
        XCTAssertEqual(cells(MarkdownCodeBlockCell.self, in: view).count, 2)
        XCTAssertEqual(cells(MarkdownTableCell.self, in: view).count, 1)
        XCTAssertEqual(cells(MarkdownRuleCell.self, in: view).count, 1)
        for cell in view.renderedCells() {
            XCTAssertGreaterThan(cell.bounds.height, 1, "\(type(of: cell)) self-sized")
            XCTAssertLessThanOrEqual(cell.frame.maxX, view.collectionView.bounds.width + 0.5, "\(type(of: cell))")
        }
    }

    func testHeadingsScaleAndH1H2HaveDividers() throws {
        let view = hostedDocument(MarkdownFixture.rich)
        let headings = cells(MarkdownHeadingCell.self, in: view)
        let h1 = try XCTUnwrap(headings.first { $0.level == 1 })
        let h3 = try XCTUnwrap(headings.first { $0.level == 3 })
        XCTAssertFalse(h1.divider.isHidden)
        XCTAssertTrue(h3.divider.isHidden)
        let h1Font = try XCTUnwrap(h1.textView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        let h3Font = try XCTUnwrap(h3.textView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertGreaterThan(h1Font.pointSize, h3Font.pointSize)
        XCTAssertEqual(h1.textView.text, "Shinphony Markdown")
    }

    func testParagraphIsSelectableNonScrollingRichText() throws {
        let view = hostedDocument(MarkdownFixture.rich)
        let paragraph = try XCTUnwrap(cells(MarkdownParagraphCell.self, in: view).first)
        let text = paragraph.textView
        XCTAssertFalse(text.isEditable)
        XCTAssertTrue(text.isSelectable)
        XCTAssertFalse(text.isScrollEnabled)
        XCTAssertEqual(text.textContainerInset, .zero)
        XCTAssertEqual(text.textContainer.lineFragmentPadding, 0)
        let string = text.attributedText.string as NSString
        let bold = string.range(of: "bold")
        let font = try XCTUnwrap(text.attributedText.attribute(.font, at: bold.location, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitBold))
        let italic = string.range(of: "italic")
        let italicFont = try XCTUnwrap(
            text.attributedText.attribute(.font, at: italic.location, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(italicFont.fontDescriptor.symbolicTraits.contains(.traitItalic))
        let struck = string.range(of: "struck")
        XCTAssertNotNil(text.attributedText.attribute(.strikethroughStyle, at: struck.location, effectiveRange: nil))
        let code = string.range(of: "inline code")
        let codeFont = try XCTUnwrap(
            text.attributedText.attribute(.font, at: code.location, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(codeFont.fontDescriptor.symbolicTraits.contains(.traitMonoSpace))
        XCTAssertNotNil(text.attributedText.attribute(.backgroundColor, at: code.location, effectiveRange: nil))
        let link = string.range(of: "link")
        XCTAssertEqual(
            text.attributedText.attribute(.link, at: link.location, effectiveRange: nil) as? URL,
            URL(string: "https://shinphony.app/docs"))
    }

    func testInlineRendererCoversBreaksAndImages() {
        let renderer = MarkdownInlineRenderer(theme: .appDark, category: .large)
        let result = renderer.render(
            [.text("a"), .softBreak, .text("b"), .hardBreak, .text("c"), .image(source: "x.png", alt: "Logo"),
             .strong([.emphasis([.text("both")])])],
            role: .body, color: ShinTheme.appDark.text)
        XCTAssertTrue(result.string.hasPrefix("a b\u{2028}c"), result.string)
        XCTAssertTrue(result.string.contains("Logo"))
        let both = (result.string as NSString).range(of: "both")
        let font = result.attribute(.font, at: both.location, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.fontDescriptor.symbolicTraits.contains([.traitBold, .traitItalic]), true)
    }

    func testTaskListShowsCheckboxSymbols() throws {
        let view = hostedDocument(MarkdownFixture.rich)
        let states = cells(MarkdownListCell.self, in: view).flatMap { $0.listView.taskStates }
        XCTAssertEqual(states, [true, false])
        let symbols = cells(MarkdownListCell.self, in: view).flatMap { $0.listView.checkboxSymbolNames }
        XCTAssertEqual(symbols, ["checkmark.square.fill", "square"])
        let checked = try XCTUnwrap(cells(MarkdownListCell.self, in: view).first?.listView.checkboxViews.first)
        XCTAssertNotNil(checked.image)
        let nested = cells(MarkdownListCell.self, in: view).first { $0.listView.depth == 0 && $0.listView.nestedListCount > 0 }
        XCTAssertNotNil(nested, "the plain bullet carries its nested list")
        let ordered = cells(MarkdownListCell.self, in: view).flatMap { $0.listView.markerTexts }
        XCTAssertTrue(ordered.contains("1."))
        XCTAssertTrue(ordered.contains("2."))
    }

    func testCalloutsUseSemanticColoursAndPlainQuotesANeutralRail() throws {
        let theme = ShinTheme.appLight
        let view = hostedDocument(MarkdownFixture.rich, theme: theme)
        let quotes = cells(MarkdownQuoteCalloutCell.self, in: view)
        let note = try XCTUnwrap(quotes.first { $0.quoteView.kind == .note })
        let warning = try XCTUnwrap(quotes.first { $0.quoteView.kind == .warning })
        let plain = try XCTUnwrap(quotes.first { $0.quoteView.kind == nil })
        XCTAssertEqual(warning.quoteView.rail.backgroundColor, theme.warning.uiColor)
        XCTAssertEqual(note.quoteView.rail.backgroundColor, theme.info.uiColor)
        XCTAssertEqual(warning.quoteView.titleLabel.text, L10n.Files.markdownCalloutWarning)
        XCTAssertFalse(warning.quoteView.titleLabel.isHidden)
        XCTAssertNotEqual(warning.quoteView.backgroundColor, theme.raised.uiColor, "callouts sit on a tinted surface")
        XCTAssertEqual(plain.quoteView.rail.backgroundColor, theme.border.uiColor)
        XCTAssertTrue(plain.quoteView.titleLabel.isHidden)
        XCTAssertEqual(warning.quoteView.rail.bounds.width, 3, accuracy: 0.01)
    }

    func testCodeBlockCopyButtonCopiesExactCodeWithA44ptTarget() throws {
        let view = hostedDocument(MarkdownFixture.rich)
        var copied: [String] = []
        view.onCopyCode = { copied.append($0) }
        let code = try XCTUnwrap(cells(MarkdownCodeBlockCell.self, in: view).first { !$0.codeView.isMermaid })
        XCTAssertEqual(code.codeView.languageLabel.text, "Swift")
        let button = code.codeView.copyButton
        XCTAssertGreaterThanOrEqual(button.bounds.width, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(button.bounds.height, ShinHitSize.touch)
        XCTAssertEqual(button.accessibilityLabel, L10n.Common.copy)
        button.tapForTesting()
        XCTAssertEqual(copied, ["let greeting = \"Hello\"\nprint(greeting) // a comment that is long enough to scroll horizontally inside the code block view"])
        XCTAssertTrue(code.codeView.isShowingCopied)
        XCTAssertEqual(button.accessibilityLabel, L10n.Common.copied)
        XCTAssertGreaterThan(code.codeView.scrollView.contentSize.width, code.codeView.scrollView.bounds.width,
                             "long lines scroll horizontally instead of wrapping")
        let mermaid = try XCTUnwrap(cells(MarkdownCodeBlockCell.self, in: view).first { $0.codeView.isMermaid })
        XCTAssertFalse(mermaid.codeView.mermaidPill.isHidden)
        XCTAssertEqual(mermaid.codeView.mermaidPill.text, "Mermaid")
        XCTAssertTrue(code.codeView.mermaidPill.isHidden)
    }

    func testTableAlignsColumnsAndBoldsTheHeader() throws {
        let view = hostedDocument(MarkdownFixture.rich)
        let table = try XCTUnwrap(cells(MarkdownTableCell.self, in: view).first).tableView
        XCTAssertEqual(table.cellLabels.count, 3, "header + 2 rows")
        XCTAssertEqual(table.cellLabels[0].map(\.text), ["Feature", "Status", "Count"])
        XCTAssertEqual(table.cellLabels[1].map(\.textAlignment), [.left, .center, .right])
        let headerFont = try XCTUnwrap(table.cellLabels[0][0].attributedText?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(headerFont.fontDescriptor.symbolicTraits.contains(.traitBold))
        XCTAssertNotEqual(table.headerBackground, table.bodyBackground)
    }

    func testRuleIsOnePixelHairline() throws {
        let theme = ShinTheme.appDark
        let view = hostedDocument(MarkdownFixture.rich, theme: theme)
        let rule = try XCTUnwrap(cells(MarkdownRuleCell.self, in: view).first)
        XCTAssertEqual(rule.line.backgroundColor, theme.hairline.uiColor)
        XCTAssertEqual(rule.line.bounds.height, 1 / max(1, rule.traitCollection.displayScale), accuracy: 0.01)
    }

    func testLinkTapForwardsToOnOpenLink() throws {
        let view = hostedDocument(MarkdownFixture.rich)
        var opened: [URL] = []
        view.onOpenLink = { opened.append($0) }
        let paragraph = try XCTUnwrap(cells(MarkdownParagraphCell.self, in: view).first)
        let range = (paragraph.textView.attributedText.string as NSString).range(of: "link")
        XCTAssertTrue(paragraph.textView.activateLink(at: range.location))
        XCTAssertFalse(paragraph.textView.activateLink(at: 0))
        XCTAssertEqual(opened, [URL(string: "https://shinphony.app/docs")!])
    }

    func testAX3ScalesBodyText() throws {
        let normal = hostedDocument(MarkdownFixture.rich, category: .large)
        let large = hostedDocument(MarkdownFixture.rich, category: .accessibilityExtraExtraExtraLarge)
        func bodySize(_ view: MarkdownDocumentView) throws -> CGFloat {
            let cell = try XCTUnwrap(cells(MarkdownParagraphCell.self, in: view).first)
            return try XCTUnwrap(cell.textView.attributedText.attribute(.font, at: 0, effectiveRange: nil) as? UIFont).pointSize
        }
        XCTAssertGreaterThan(try bodySize(large), try bodySize(normal) * 1.8)
    }

    func testContainerKeepsPreviewIdentityAndCardStyle() {
        let theme = ShinTheme.appLight
        let view = MarkdownDocumentView(theme: theme)
        XCTAssertEqual(view.accessibilityIdentifier, "preview.markdown")
        XCTAssertEqual(view.accessibilityLabel, L10n.Files.markdownPreview)
        XCTAssertEqual(view.layer.cornerRadius, ShinRadius.cardContinuous)
        XCTAssertEqual(view.layer.borderWidth, 0.5)
        XCTAssertEqual(view.backgroundColor, theme.raised.uiColor)
        XCTAssertTrue(view.collectionView.collectionViewLayout is UICollectionViewCompositionalLayout)
    }

    func testLongDocumentIsVirtualized() {
        let view = hostedDocument(MarkdownFixture.large(kib: 150), height: 852)
        XCTAssertGreaterThan(view.blockCount, 2000)
        XCTAssertLessThan(view.renderedBlockCount, 80, "only the visible rows have cells")
    }

    func testPreviewControllerUsesTheDocumentViewAndRoutesLinksAndCopy() async throws {
        let backend = MarkdownUIKitBackend()
        backend.seed("/srv/README.md", MarkdownFixture.rich)
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        let vc = FilePreviewViewController(model: model, theme: .appDark)
        var opened: [URL] = []
        var copied: [String] = []
        vc.onOpenMarkdownLink = { opened.append($0) }
        vc.copyText = { copied.append($0) }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        await model.open(RemoteEntry(name: "README.md", path: "/srv/README.md", kind: .file))
        XCTAssertGreaterThan(vc.markdownDocumentView.blockCount, 0, "<= 64 KiB applies synchronously")
        XCTAssertFalse(vc.markdownDocumentView.isHidden)
        await settle(vc.view)
        let paragraph = try XCTUnwrap(vc.markdownDocumentView.renderedCells().compactMap { $0 as? MarkdownParagraphCell }.first)
        let range = (paragraph.textView.attributedText.string as NSString).range(of: "link")
        XCTAssertTrue(paragraph.textView.activateLink(at: range.location))
        XCTAssertEqual(opened, [URL(string: "https://shinphony.app/docs")!])
        vc.markdownDocumentView.onCopyCode?("code")
        XCTAssertEqual(copied, ["code"])
    }

    func testSmallMarkdownAppliesSynchronouslyAndLargeParsesOffMain() async throws {
        let backend = MarkdownUIKitBackend()
        backend.seed("/srv/small.md", "# Small\n\nBody.")
        backend.seed("/srv/large.md", MarkdownFixture.large(kib: 80))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        let vc = FilePreviewViewController(model: model, theme: .appDark)
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)
        await model.open(RemoteEntry(name: "small.md", path: "/srv/small.md", kind: .file))
        XCTAssertEqual(vc.markdownDocumentView.blockCount, 2)
        XCTAssertFalse(vc.isParsingMarkdown)
        await model.open(RemoteEntry(name: "large.md", path: "/srv/large.md", kind: .file))
        XCTAssertTrue(vc.isParsingMarkdown, "> 64 KiB parses off the main thread")
        for _ in 0 ..< 300 where vc.isParsingMarkdown { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(vc.isParsingMarkdown)
        XCTAssertGreaterThan(vc.markdownDocumentView.blockCount, 500)
    }

    func testStaleLargeParseIsDiscardedByTheGenerationGuard() async throws {
        let backend = MarkdownUIKitBackend()
        let slow = "# Slow\n\n" + MarkdownFixture.large(kib: 70)
        backend.seed("/srv/slow.md", slow)
        backend.seed("/srv/fast.md", "# Fast\n\nDone.")
        backend.seed("/srv/big.md", "# Big\n\n" + MarkdownFixture.large(kib: 70))
        let model = FilePreviewModel(backend: backend, directory: "/srv")
        let vc = FilePreviewViewController(model: model, theme: .appDark)
        vc.parseMarkdown = { text in
            if text.hasPrefix("# Slow") { Thread.sleep(forTimeInterval: 0.3) }
            return MarkdownParser.parse(text)
        }
        HostRender.host(vc, size: HostRender.Device.iPhone.size, theme: .dark)

        await model.open(RemoteEntry(name: "slow.md", path: "/srv/slow.md", kind: .file))
        let slowGeneration = vc.markdownGeneration
        await model.open(RemoteEntry(name: "fast.md", path: "/srv/fast.md", kind: .file))
        XCTAssertGreaterThan(vc.markdownGeneration, slowGeneration)
        XCTAssertEqual(vc.markdownDocumentView.document.blocks.first, .heading(level: 1, inlines: [.text("Fast")]))
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(vc.markdownDocumentView.document.blocks.first, .heading(level: 1, inlines: [.text("Fast")]),
                       "the slow parse finished later and was dropped")

        await model.open(RemoteEntry(name: "slow.md", path: "/srv/slow.md", kind: .file))
        await model.open(RemoteEntry(name: "big.md", path: "/srv/big.md", kind: .file))
        for _ in 0 ..< 300 where vc.isParsingMarkdown { try await Task.sleep(nanoseconds: 10_000_000) }
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(vc.markdownDocumentView.document.blocks.first, .heading(level: 1, inlines: [.text("Big")]))
    }

    func testParseAndApply150KiBWithinFrameBudget() {
        let text = MarkdownFixture.large(kib: 150)
        XCTAssertGreaterThanOrEqual(text.utf8.count, 150 * 1024)
        let view = MarkdownDocumentView(theme: .appDark)
        view.frame = CGRect(origin: .zero, size: HostRender.Device.iPhone.size)
        var samples: [Double] = []
        for _ in 0 ..< 7 {
            let start = DispatchTime.now().uptimeNanoseconds
            view.apply(MarkdownParser.parse(text), category: .large)
            let end = DispatchTime.now().uptimeNanoseconds
            samples.append(Double(end - start) / 1_000_000)
        }
        let sorted = samples.sorted()
        let median = sorted[sorted.count / 2]
        view.layoutIfNeeded()
        print("#967 PR2 150KiB parse+apply ms: median \(String(format: "%.2f", median)) best \(String(format: "%.2f", sorted[0])) samples \(samples.map { String(format: "%.2f", $0) })")
        if let directory = HostRender.outputDirectory {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try? "parse+apply 150KiB median_ms=\(median) best_ms=\(sorted[0]) blocks=\(view.blockCount)\n"
                .write(to: directory.appendingPathComponent("perf-150kib.txt"), atomically: true, encoding: .utf8)
        }
        XCTAssertLessThanOrEqual(median, 16)
        XCTAssertGreaterThan(view.blockCount, 2000)
    }

    func testHostRendersEightRichMarkdownScenes() async throws {
        let devices: [HostRender.Device] = [.iPhone, .iPad]
        let themes: [(String, ShinTheme, HostRender.Theme)] = [("light", .appLight, .light), ("dark", .appDark, .dark)]
        let categories: [(String, UIContentSizeCategory)] = [
            ("default", .large), ("ax3", .accessibilityExtraExtraExtraLarge),
        ]
        var scenes = 0
        var written = 0
        for device in devices {
            for (themeName, theme, hostTheme) in themes {
                for (categoryName, category) in categories {
                    let backend = MarkdownUIKitBackend()
                    backend.seed("/srv/README.md", MarkdownFixture.rich)
                    let model = FilePreviewModel(backend: backend, directory: "/srv")
                    await model.open(RemoteEntry(name: "README.md", path: "/srv/README.md", kind: .file))
                    let vc = FilePreviewViewController(model: model, theme: theme)
                    let name = "md-\(device.name)-\(themeName)-\(categoryName)"
                    let data = try HostRender.png(of: vc, size: device.size, theme: hostTheme, contentSizeCategory: category)
                    XCTAssertGreaterThan(data.count, 3000, name)
                    XCTAssertGreaterThan(vc.markdownDocumentView.renderedBlockCount, 0, name)

                    let document = MarkdownDocumentView(theme: theme)
                    let host = UIViewController()
                    host.view.backgroundColor = theme.canvas.uiColor
                    host.view.addSubview(document)
                    let width = device.size.width - 2 * CGFloat(ShinSpacing.lg)
                    document.frame = CGRect(x: ShinSpacing.lg, y: ShinSpacing.lg, width: width, height: device.size.height)
                    HostRender.host(host, size: device.size, theme: hostTheme, contentSizeCategory: category)
                    document.apply(MarkdownParser.parse(MarkdownFixture.rich), category: category)
                    var height = device.size.height
                    for _ in 0 ..< 4 {
                        document.layoutIfNeeded()
                        document.collectionView.layoutIfNeeded()
                        height = max(height, document.collectionView.contentSize.height
                            + document.collectionView.adjustedContentInset.top
                            + document.collectionView.adjustedContentInset.bottom)
                        document.frame.size.height = height
                    }
                    let fullSize = CGSize(width: device.size.width, height: height + 2 * CGFloat(ShinSpacing.lg))
                    let full = try HostRender.png(of: host, size: fullSize, theme: hostTheme, contentSizeCategory: category)
                    XCTAssertEqual(document.renderedBlockCount, document.blockCount, "\(name) full document")
                    for cell in document.renderedCells() {
                        XCTAssertLessThanOrEqual(cell.frame.maxX, document.collectionView.bounds.width + 0.5,
                                                 "\(name) \(type(of: cell)) overflows")
                    }
                    for button in all(ShinIconButton.self, in: document) {
                        XCTAssertGreaterThanOrEqual(button.bounds.width, ShinHitSize.touch, name)
                        XCTAssertGreaterThanOrEqual(button.bounds.height, ShinHitSize.touch, name)
                    }
                    scenes += 1
                    if let directory = HostRender.outputDirectory {
                        try HostRender.write(data, name: name, to: directory)
                        try HostRender.write(full, name: name + "-full", to: directory)
                        written += 2
                    }
                }
            }
        }
        XCTAssertEqual(scenes, 8)
        if HostRender.outputDirectory != nil { XCTAssertEqual(written, 16) }
    }
}
#endif
