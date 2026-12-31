import XCTest
@testable import ShinMarkdown

final class MarkdownParserTests: XCTestCase {
    private func parse(_ text: String) -> [MarkdownBlock] {
        MarkdownParser.parse(text).blocks
    }

    func testEmptyInputGivesEmptyDocument() {
        XCTAssertEqual(parse(""), [])
        XCTAssertEqual(parse("\n\n  \n"), [])
    }

    func testHeadingsOneThroughSix() {
        let blocks = parse((1...6).map { String(repeating: "#", count: $0) + " H\($0)" }.joined(separator: "\n\n"))
        XCTAssertEqual(blocks, (1...6).map { .heading(level: $0, inlines: [.text("H\($0)")]) })
    }

    func testSetextHeading() {
        XCTAssertEqual(parse("Title\n=====\n\nSub\n---"), [
            .heading(level: 1, inlines: [.text("Title")]),
            .heading(level: 2, inlines: [.text("Sub")])
        ])
    }

    func testParagraphsSplitOnBlankLine() {
        XCTAssertEqual(parse("one\n\ntwo"), [.paragraph([.text("one")]), .paragraph([.text("two")])])
    }

    func testStrongEmphasisStrikethroughAndCode() {
        XCTAssertEqual(parse("**b** *i* ~~s~~ `c`"), [.paragraph([
            .strong([.text("b")]), .text(" "), .emphasis([.text("i")]), .text(" "),
            .strikethrough([.text("s")]), .text(" "), .code("c")
        ])])
    }

    func testNestedInlineStyles() {
        XCTAssertEqual(parse("**bold *and italic***"), [.paragraph([
            .strong([.text("bold "), .emphasis([.text("and italic")])])
        ])])
    }

    func testLinkWithStyledChildren() {
        XCTAssertEqual(parse("[**go**](https://example.com/a?b=1&c=2)"), [.paragraph([
            .link(destination: "https://example.com/a?b=1&c=2", children: [.strong([.text("go")])])
        ])])
    }

    func testPermissiveAutolink() {
        XCTAssertEqual(parse("see https://example.com now"), [.paragraph([
            .text("see "),
            .link(destination: "https://example.com", children: [.text("https://example.com")]),
            .text(" now")
        ])])
    }

    func testImageKeepsSourceAndAlt() {
        XCTAssertEqual(parse("![a *cat*](cat.png)"), [.paragraph([.image(source: "cat.png", alt: "a cat")])])
    }

    func testSoftAndHardBreaks() {
        XCTAssertEqual(parse("a\nb"), [.paragraph([.text("a"), .softBreak, .text("b")])])
        XCTAssertEqual(parse("a  \nb"), [.paragraph([.text("a"), .hardBreak, .text("b")])])
        XCTAssertEqual(parse("a\\\nb"), [.paragraph([.text("a"), .hardBreak, .text("b")])])
    }

    func testFencedCodeBlockWithLanguage() {
        XCTAssertEqual(parse("```swift\nlet a = 1\n\nlet b = 2\n```"), [
            .codeBlock(language: "swift", code: "let a = 1\n\nlet b = 2")
        ])
    }

    func testFencedCodeBlockWithoutLanguage() {
        XCTAssertEqual(parse("```\nplain\n```"), [.codeBlock(language: nil, code: "plain")])
    }

    func testTildeFenceKeepsBackticksInside() {
        XCTAssertEqual(parse("~~~\n```\n~~~"), [.codeBlock(language: nil, code: "```")])
    }

    func testIndentedCodeBlock() {
        XCTAssertEqual(parse("    a < b\n    c"), [.codeBlock(language: nil, code: "a < b\nc")])
    }

    func testMermaidFenceIsRecognised() {
        let blocks = parse("```mermaid\ngraph TD\n  A-->B\n```\n\n```Mermaid\nx\n```\n\n```swift\nx\n```")
        XCTAssertEqual(blocks.map(\.isMermaid), [true, true, false])
        XCTAssertEqual(blocks.first, .codeBlock(language: "mermaid", code: "graph TD\n  A-->B"))
    }

    func testMalformedUnclosedFenceRunsToTheEnd() {
        XCTAssertEqual(parse("before\n\n```js\nconst a = 1;\nconst b = 2;"), [
            .paragraph([.text("before")]),
            .codeBlock(language: "js", code: "const a = 1;\nconst b = 2;")
        ])
    }

    func testBlockquoteHoldsNestedBlocks() {
        XCTAssertEqual(parse("> quoted\n>\n> - item"), [.blockquote([
            .paragraph([.text("quoted")]),
            .list(ordered: false, start: 1, items: [MarkdownListItem(blocks: [.paragraph([.text("item")])])])
        ])])
    }

    func testUnorderedListTight() {
        XCTAssertEqual(parse("- a\n- b"), [.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [.paragraph([.text("a")])]),
            MarkdownListItem(blocks: [.paragraph([.text("b")])])
        ])])
    }

    func testOrderedListKeepsStart() {
        XCTAssertEqual(parse("3. a\n4. b"), [.list(ordered: true, start: 3, items: [
            MarkdownListItem(blocks: [.paragraph([.text("a")])]),
            MarkdownListItem(blocks: [.paragraph([.text("b")])])
        ])])
    }

    func testNestedLists() {
        XCTAssertEqual(parse("- a\n  1. x\n  2. y\n- b"), [.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [
                .paragraph([.text("a")]),
                .list(ordered: true, start: 1, items: [
                    MarkdownListItem(blocks: [.paragraph([.text("x")])]),
                    MarkdownListItem(blocks: [.paragraph([.text("y")])])
                ])
            ]),
            MarkdownListItem(blocks: [.paragraph([.text("b")])])
        ])])
    }

    func testLooseListItemsKeepParagraphs() {
        XCTAssertEqual(parse("- a\n\n- b"), [.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [.paragraph([.text("a")])]),
            MarkdownListItem(blocks: [.paragraph([.text("b")])])
        ])])
    }

    func testTaskListStates() {
        XCTAssertEqual(parse("- [x] done\n- [ ] todo\n- plain"), [.list(ordered: false, start: 1, items: [
            MarkdownListItem(blocks: [.paragraph([.text("done")])], taskChecked: true),
            MarkdownListItem(blocks: [.paragraph([.text("todo")])], taskChecked: false),
            MarkdownListItem(blocks: [.paragraph([.text("plain")])], taskChecked: nil)
        ])])
    }

    func testCalloutKinds() {
        for kind in MarkdownCalloutKind.allCases {
            let marker = kind.rawValue.uppercased()
            XCTAssertEqual(parse("> [!\(marker)]\n> body *here*"), [
                .callout(kind: kind, blocks: [.paragraph([.text("body "), .emphasis([.text("here")])])])
            ], marker)
        }
    }

    func testPlainQuoteStaysBlockquote() {
        XCTAssertEqual(parse("> [!UNKNOWN]\n> x").first.map { if case .blockquote = $0 { true } else { false } }, true)
    }

    func testTableWithAlignments() {
        let table = "| L | C | R | N |\n|:--|:-:|--:|---|\n| a | **b** | c | d |\n| e | f | g | h |"
        XCTAssertEqual(parse(table), [.table(
            alignments: [.left, .center, .right, .none],
            headers: [[.text("L")], [.text("C")], [.text("R")], [.text("N")]],
            rows: [
                [[.text("a")], [.strong([.text("b")])], [.text("c")], [.text("d")]],
                [[.text("e")], [.text("f")], [.text("g")], [.text("h")]]
            ])])
    }

    func testTableWithEscapedPipeAndCode() {
        XCTAssertEqual(parse("| a | b |\n|---|---|\n| x \\| y | `z` |"), [.table(
            alignments: [.none, .none],
            headers: [[.text("a")], [.text("b")]],
            rows: [[[.text("x | y")], [.code("z")]]])])
    }

    func testThematicBreaks() {
        XCTAssertEqual(parse("a\n\n---\n\n***\n\n___"), [
            .paragraph([.text("a")]), .thematicBreak, .thematicBreak, .thematicBreak
        ])
    }

    func testNamedAndNumericEntities() {
        XCTAssertEqual(parse("&amp; &lt; &gt; &quot; &#39; &mdash; &#x41; &copy;"), [
            .paragraph([.text("& < > \" ' — A ©")])
        ])
    }

    func testUnknownEntityStaysLiteral() {
        XCTAssertEqual(parse("&notanentity; x"), [.paragraph([.text("&notanentity; x")])])
    }

    func testEntityInsideCodeSpanIsNotDecoded() {
        XCTAssertEqual(parse("`&amp;`"), [.paragraph([.code("&amp;")])])
    }

    func testBackslashEscapes() {
        XCTAssertEqual(parse("\\*not em\\* \\# x"), [.paragraph([.text("*not em* # x")])])
    }

    func testCJKAndEmojiSurvive() {
        XCTAssertEqual(parse("# 你好 👋\n\n**世界** 🇯🇵 e\u{301}"), [
            .heading(level: 1, inlines: [.text("你好 👋")]),
            .paragraph([.strong([.text("世界")]), .text(" 🇯🇵 e\u{301}")])
        ])
    }

    func testInlineAndBlockHTMLAreKeptAsText() {
        XCTAssertEqual(parse("a <b>x</b>"), [.paragraph([.text("a <b>x</b>")])])
        XCTAssertEqual(parse("<div>raw</div>"), [.paragraph([.text("<div>raw</div>")])])
    }

    func testNullByteBecomesReplacementCharacter() {
        XCTAssertEqual(parse("a\u{0}b"), [.paragraph([.text("a\u{FFFD}b")])])
    }

    func testCRLFAndCRLineEndings() {
        XCTAssertEqual(parse("# A\r\n\r\nb\rc"), [
            .heading(level: 1, inlines: [.text("A")]),
            .paragraph([.text("b"), .softBreak, .text("c")])
        ])
    }

    func testPlainTextDropsMarkup() {
        let document = MarkdownParser.parse("# T\n\nSome **bold** [link](u) `c`\n\n- [x] a\n\n| H |\n|---|\n| v |\n\n```\ncode\n```")
        XCTAssertEqual(MarkdownParser.plainText(document), "T\nSome bold link c\na\nH\nv\ncode")
    }

    func testPlainTextOfInlinesIncludesImageAlt() {
        XCTAssertEqual(MarkdownParser.plainText([.text("a "), .image(source: "x", alt: "alt"), .softBreak, .code("c")]), "a alt c")
    }

    func testDeeplyNestedQuotesDoNotCrash() {
        let blocks = parse(String(repeating: "> ", count: 200) + "deep")
        XCTAssertEqual(blocks.count, 1)
    }

    func testPathologicalInputsFinishQuickly() {
        let inputs = [
            String(repeating: "*", count: 20_000),
            String(repeating: "[", count: 20_000),
            String(repeating: "`", count: 20_000),
            String(repeating: "- ", count: 5_000),
            String(repeating: "|a", count: 5_000) + "\n" + String(repeating: "|-", count: 5_000)
        ]
        let start = ContinuousClock.now
        for input in inputs { _ = parse(input) }
        XCTAssertLessThan(start.duration(to: .now), .seconds(5))
    }
}
