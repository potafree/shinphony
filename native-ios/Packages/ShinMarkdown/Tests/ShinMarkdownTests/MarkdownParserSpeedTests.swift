import XCTest
@testable import ShinMarkdown

final class MarkdownParserSpeedTests: XCTestCase {
    private static let words = [
        "protocol", "channel", "engine", "parser", "adaptive", "glyph", "renderer", "viewport", "widget",
        "transport", "lattice", "buffer", "cache", "scroll", "gesture", "daemon", "shell", "host", "stream"
    ]

    private static func sentence(_ seed: Int, count: Int) -> String {
        (0..<count).map { words[(seed &* 31 &+ $0 &* 7) % words.count] }.joined(separator: " ") + "."
    }

    static func guideFixture(minimumBytes: Int) -> String {
        var text = "# Architecture Guide\n\n"
        var index = 0
        while text.utf8.count < minimumBytes {
            text += "## Section \(index): Incremental parser\n\n"
            for paragraph in 0..<3 {
                text += sentence(index + paragraph, count: 12) + " With **bold**, `code` and a [link](https://example.com/\(index)).\n\n"
            }
            text += "| Component | Latency (ms) | Memory (MB) | Notes |\n|---|---|---|---|\n"
            for row in 0..<6 {
                text += "| parser-\(row) | \(row * 71 % 500) | \(row * 53 % 400) | \(sentence(row + index, count: 6)) |\n"
            }
            text += "\n- \(sentence(index, count: 8))\n- \(sentence(index + 1, count: 8))\n  - \(sentence(index + 2, count: 5))\n"
            text += "- [x] \(sentence(index + 3, count: 8))\n\n"
            text += "> [!NOTE]\n> \(sentence(index, count: 9))\n\n"
            text += "```swift\n"
            for line in 0..<6 { text += "func step_\(line)(input: Int) -> Int { return input * \(line * 13 % 90) }\n" }
            text += "```\n\n"
            index += 1
        }
        return text
    }

    static func denseFixture(minimumBytes: Int) -> String {
        let section = """
        ## Section __N__

        Paragraph with **bold**, *italic*, ~~strike~~, `code`, a [link](https://example.com/path?q=1&r=2) and an
        image ![alt](img.png). It also carries entities &amp; &mdash; and CJK 你好世界 plus emoji 👋.

        > [!NOTE]
        > Callout body with `inline` code.

        - [x] done item
        - [ ] open item
          1. nested one
          2. nested two

        | Name | Count | Share |
        |:-----|------:|:-----:|
        | alpha | 1 | 10% |
        | beta | 22 | 20% |

        ```mermaid
        graph TD
          A --> B
        ```

        ---

        """
        var text = ""
        var index = 0
        while text.utf8.count < minimumBytes {
            text += section.replacingOccurrences(of: "__N__", with: String(index))
            index += 1
        }
        return text
    }

    private static var budgetScale: Double {
        #if DEBUG
        10.0
        #else
        1.0
        #endif
    }

    private func meanMilliseconds(_ text: String, runs: Int = 20) -> Double {
        _ = MarkdownParser.parse(text)
        var total = 0.0
        for _ in 0..<runs {
            let start = ContinuousClock.now
            let document = MarkdownParser.parse(text)
            let elapsed = start.duration(to: .now)
            total += Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
            XCTAssertFalse(document.blocks.isEmpty)
        }
        return total / Double(runs)
    }

    func testFixturesAreAtLeast150KiB() {
        XCTAssertGreaterThanOrEqual(Self.guideFixture(minimumBytes: 150 * 1024).utf8.count, 150 * 1024)
        XCTAssertGreaterThanOrEqual(Self.denseFixture(minimumBytes: 150 * 1024).utf8.count, 150 * 1024)
    }

    func testParses150KiBGuideWithinTwoMilliseconds() {
        let mean = meanMilliseconds(Self.guideFixture(minimumBytes: 150 * 1024))
        print("ShinMarkdown 150KiB guide parse mean ms: \(mean)")
        XCTAssertLessThanOrEqual(mean, 2.0 * Self.budgetScale)
    }

    func testParses150KiBDenseStressWithinFourMilliseconds() {
        let mean = meanMilliseconds(Self.denseFixture(minimumBytes: 150 * 1024))
        print("ShinMarkdown 150KiB dense parse mean ms: \(mean)")
        XCTAssertLessThanOrEqual(mean, 4.0 * Self.budgetScale)
    }
}
