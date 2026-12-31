import Foundation
import TerminalCore
@testable import TerminalUI
import XCTest

/// NR-HITCH: property test over the link scan (`links(inRows:)` and
/// `decorationRanges`), which once trapped on an inverted `ClosedRange`
/// when a wrapped line carried a link below the scanned rows. Fixed seeds;
/// widths 20...200; wrapped lines with URLs, OSC 8 links, file paths, wide
/// characters and Codex-style scheme-only hard wraps; scanned windows at
/// random tops, at the viewport-like `top-1...top+rows` and with their top
/// or bottom edge on the first, last, previous and next row of each link.
/// A trap ends the process, so finishing is the "no trap" assertion.
final class TerminalLinkScanPropertyTests: XCTestCase {
    struct Generator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state >> 33
        }
        mutating func int(_ range: ClosedRange<Int>) -> Int {
            range.lowerBound + Int(next() % UInt64(range.count))
        }
        mutating func chance(_ percent: Int) -> Bool { int(0 ... 99) < percent }
        mutating func pick<T>(_ items: [T]) -> T { items[int(0 ... items.count - 1)] }
    }

    static func word(_ g: inout Generator) -> String {
        g.pick(["plain", "words", "and", "more", "中文字", "😀", "build", "step", "…", "⎿", "x", "λ", "→"])
            + (g.chance(30) ? String(repeating: "y", count: g.int(1 ... 30)) : "")
    }

    static func url(_ g: inout Generator) -> String {
        let host = g.pick(["example.com", "github.com/o/r/pull/\(g.int(1 ... 9999))", "docs.example.org", "localhost:4174"])
        let path = (0 ..< g.int(0 ... 6)).map { _ in g.pick(["a", "path", "segment_\(g.int(0 ... 99))", "x%20y", "中"]) }
            .joined(separator: "/")
        let query = g.chance(40) ? "?q=\(g.int(0 ... 999))&s=" + String(repeating: "z", count: g.int(0 ... 60)) : ""
        let tail = g.chance(20) ? g.pick([").", ",", ")", "]"]) : ""
        return g.pick(["https://", "http://", "www."]) + host + "/" + path + query + tail
    }

    /// One line of output (no trailing newline).
    static func line(_ g: inout Generator, cols: Int) -> String {
        switch g.int(0 ... 9) {
        case 0:
            return ""
        case 1:
            let target = url(&g)
            return "see \u{1B}]8;;https://\(target.hasPrefix("www.") ? target : "osc8.example/\(g.int(0 ... 99))")\u{07}"
                + String(repeating: "link ", count: g.int(1 ... 40)) + "\u{1B}]8;;\u{07} after"
        case 2:
            let indent = String(repeating: " ", count: g.int(0 ... 8))
            return "  Preview: \u{1B}[4mhttp://\u{1B}[0m\r\n\(indent)\u{1B}[4mlocalhost:\(g.int(1 ... 9999))/\(g.pick(["", "a/b", "x"]))\u{1B}[0m"
        case 3:
            return "src/lib/path_\(g.int(0 ... 999)).ts:\(g.int(1 ... 300)) " + url(&g)
        default:
            var parts: [String] = []
            let target = g.int(1 ... max(2, cols * g.int(1 ... 4) / 6))
            while parts.joined(separator: " ").count < target {
                parts.append(g.chance(25) ? url(&g) : word(&g))
            }
            if g.chance(50) { parts.append(url(&g)) }
            let colored = g.chance(30) ? "\u{1B}[3\(g.int(1 ... 6))m" : ""
            return colored + parts.joined(separator: " ") + (colored.isEmpty ? "" : "\u{1B}[0m")
        }
    }

    func testScanNeverTrapsAndKeepsRangesInsideTheScannedRows() throws {
        let began = Date()
        var cases = 0
        var linksSeen = 0
        var failures: [String] = []
        for seed in UInt64(1) ... 70 {
            var g = Generator(state: seed &* 0x9E3779B97F4A7C15)
            let cols = g.int(20 ... 200)
            let rows = g.int(6 ... 40)
            let terminal = try Terminal(cols: cols, rows: rows, scrollbackLines: 10000)
            defer { terminal.close() }
            let lineCount = g.int(rows / 2 ... rows * 4)
            terminal.writeString((0 ..< lineCount).map { _ in Self.line(&g, cols: cols) }.joined(separator: "\r\n"))
            let count = terminal.scrollbackRows + terminal.rows
            let all = TerminalBufferLinks.links(inRows: 0 ... count - 1, in: terminal)
            linksSeen += all.count

            var windows: [ClosedRange<Int>] = []
            for _ in 0 ..< 10 {
                let top = g.int(0 ... count - 1)
                windows.append(max(top - 1, 0) ... top + rows)
            }
            for link in all.prefix(4) {
                guard let start = link.bufferStart?.row, let end = link.bufferEnd?.row else { continue }
                for edge in Set([start - 1, start, start + 1, end - 1, end, end + 1]) where edge >= 0 {
                    let height = g.int(0 ... rows)
                    windows.append(edge ... edge + height)
                    windows.append(max(edge - height, 0) ... edge)
                }
            }
            windows.append(count - 1 ... count + rows)

            for (index, window) in windows.enumerated() {
                cases += 1
                let found = TerminalBufferLinks.links(inRows: window, in: terminal)
                let ranges = TerminalBufferLinks.decorationRanges(of: found, inRows: window, in: terminal)
                let first = max(window.lowerBound, 0)
                let last = min(window.upperBound, count - 1)
                for range in ranges {
                    let inside = range.start.row == range.end.row && range.start.row >= first && range.start.row <= last
                        && range.start.col >= 0 && range.start.col < range.end.col && range.end.col <= cols
                    if !inside, failures.count < 8 {
                        failures.append("seed \(seed) cols \(cols) window \(window): \(range)")
                    }
                }
                guard index == 0 else { continue }
                XCTAssertEqual(ranges, TerminalBufferLinks.decorationRanges(inRows: window, in: terminal))
                for link in found {
                    guard let start = link.bufferStart, let end = link.bufferEnd else { continue }
                    if (end.row, end.col) <= (start.row, start.col), failures.count < 8 {
                        failures.append("seed \(seed) cols \(cols): empty link \(link.text)")
                    }
                    _ = TerminalBufferLinks.link(at: start, in: terminal)
                }
            }
        }
        let seconds = Date().timeIntervalSince(began)
        print(String(format: "NRHITCH link-scan property cases=%d links=%d seconds=%.2f", cases, linksSeen, seconds))
        XCTAssertGreaterThanOrEqual(cases, 2000)
        XCTAssertGreaterThan(linksSeen, 500, "the generator must place links")
        XCTAssertTrue(failures.isEmpty, failures.joined(separator: "\n"))
    }
}
