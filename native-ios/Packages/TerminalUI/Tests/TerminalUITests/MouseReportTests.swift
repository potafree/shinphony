import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class MouseReportTests: XCTestCase {
    private static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0 ..< 5 { url = url.deletingLastPathComponent() }
        return url
    }()

    private static func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("fixtures/ghostty_vt/\(name)"))
    }

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    private func show(_ hexBytes: String?) -> String {
        guard let hexBytes, !hexBytes.isEmpty else { return "none" }
        var out = "\""
        var index = hexBytes.startIndex
        while index < hexBytes.endIndex {
            let next = hexBytes.index(index, offsetBy: 2)
            let pair = String(hexBytes[index ..< next])
            let byte = Int(pair, radix: 16)!
            if byte == 0x1B {
                out += "\\e"
            } else if byte < 0x20 || byte >= 0x7F || byte == 0x22 || byte == 0x5C {
                out += "\\x\(pair)"
            } else {
                out.append(Character(UnicodeScalar(byte)!))
            }
            index = next
        }
        return out + "\""
    }

    func testMouseDifferencesFileMatchesThroughTheReporter() throws {
        let golden = try XCTUnwrap(JSONSerialization.jsonObject(with: Self.fixture("xterm_golden.json")) as? [String: Any])
        let reporter = try MouseReporter()
        let setup: [String: String] = [
            "x10": "\u{1B}[?9h", "normal": "\u{1B}[?1000h", "button": "\u{1B}[?1002h",
            "any": "\u{1B}[?1003h", "normal_sgr": "\u{1B}[?1000h\u{1B}[?1006h",
            "button_sgr": "\u{1B}[?1002h\u{1B}[?1006h", "normal_utf8": "\u{1B}[?1000h\u{1B}[?1005h",
            "normal_urxvt": "\u{1B}[?1000h\u{1B}[?1015h",
        ]
        let buttons: [String: MouseButton] = [
            "left": .left, "middle": .middle, "right": .right,
            "wheelUp": .wheelUp, "wheelDown": .wheelDown, "wheelLeft": .wheelLeft, "wheelRight": .wheelRight,
        ]
        var differences: [String] = []
        var compared = 0
        for entry in try XCTUnwrap(golden["mouse"] as? [[String: Any]]) {
            let terminal = try Terminal(cols: 200, rows: 50)
            defer { terminal.close() }
            terminal.writeString(try XCTUnwrap(setup[entry["mode"] as! String]))
            let down = entry["state"] as! String == "down"
            let bytes = try reporter.report(try XCTUnwrap(buttons[entry["button"] as! String]),
                                            action: down ? .press : .release,
                                            col: entry["x"] as! Int, row: entry["y"] as! Int,
                                            terminal: terminal, cellPixelWidth: 10, cellPixelHeight: 20)
            compared += 1
            let ghostty = hex(bytes)
            let xterm = entry["out"] as? String
            if (xterm ?? "") == ghostty { continue }
            differences.append(
                "\(entry["mode"]!) \(entry["button"]!) \(entry["state"]!) at \(entry["x"]!),\(entry["y"]!): xterm \(show(xterm)) ghostty \(show(ghostty))")
        }
        XCTAssertGreaterThan(compared, 0)
        let expected = String(decoding: try Self.fixture("mouse_differences.txt"), as: UTF8.self)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", expected)
    }

    private final class Box {
        var writes: [Data] = []
        var text: String { String(decoding: writes.reduce(Data(), +), as: UTF8.self) }
    }

    private func make(cols: Int = 20, rows: Int = 5) throws -> (TerminalController, Terminal, Box) {
        let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
        let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
        _ = controller.layout(viewSize: CGSize(width: Double(cols) * 8, height: Double(rows) * 17))
        let box = Box()
        controller.onSend = { box.writes.append($0) }
        return (controller, terminal, box)
    }

    func testTheAlternateScreenFallsBackToArrowKeysWhenNotReported() throws {
        let (c, _, box) = try make()
        c.feed(Data("\u{1B}[?1049h".utf8))
        XCTAssertTrue(c.sendScrollEvents(2, at: CGPoint(x: 10, y: 10)))
        XCTAssertEqual(box.text, "\u{1B}[B\u{1B}[B")
        box.writes.removeAll()
        XCTAssertTrue(c.sendScrollEvents(-1, at: .zero))
        XCTAssertEqual(box.text, "\u{1B}[A")
    }

    func testTheAlternateScreenSendsWheelReportsWhenTheProgramTracksTheMouse() throws {
        let (c, _, box) = try make()
        c.feed(Data("\u{1B}[?1049h\u{1B}[?1002h\u{1B}[?1006h".utf8))
        XCTAssertTrue(c.sendScrollEvents(3, at: CGPoint(x: 8 * 2 + 1, y: 17 + 1)))
        XCTAssertEqual(box.text, String(repeating: "\u{1B}[<65;3;2M", count: 3))
        XCTAssertEqual(box.writes.count, 1)
        box.writes.removeAll()
        XCTAssertTrue(c.sendScrollEvents(-2, at: .zero))
        XCTAssertEqual(box.text, String(repeating: "\u{1B}[<64;1;1M", count: 2))
    }

    func testWheelReportsOnThePrimaryScreenLeaveTheLocalViewportAlone() throws {
        let (c, t, box) = try make()
        c.feed(Data((1 ... 30).map { "line \($0)\r\n" }.joined().utf8))
        c.feed(Data("\u{1B}[?1000h\u{1B}[?1006h".utf8))
        XCTAssertTrue(c.sendScrollEvents(-4, at: .zero))
        XCTAssertEqual(box.text, String(repeating: "\u{1B}[<64;1;1M", count: 4))
        XCTAssertTrue(t.viewportAtBottom)
        XCTAssertTrue(c.follow.isFollowing)
    }

    func testLocalScrollbackStillScrollsWithoutWheelEvents() throws {
        let (c, _, box) = try make()
        c.feed(Data((1 ... 30).map { "line \($0)\r\n" }.joined().utf8))
        XCTAssertFalse(c.sendScrollEvents(3, at: .zero))
        XCTAssertTrue(box.writes.isEmpty)
    }

    func testHcOnThePrimaryScreenNeverSendsWheelReports() throws {
        let (c, _, box) = try make()
        c.scrollSource = .hc
        c.feed(Data("\u{1B}[?1002h\u{1B}[?1006h".utf8))
        XCTAssertFalse(c.sendScrollEvents(3, at: .zero))
        XCTAssertTrue(box.writes.isEmpty)
    }

    func testATapReportsABalancedClickPairWhenTheProgramTracksTheMouse() throws {
        let (c, _, box) = try make()
        XCTAssertFalse(c.reportsMouseClicks)
        XCTAssertFalse(c.reportTap(at: CGPoint(x: 4, y: 8)))
        XCTAssertTrue(box.writes.isEmpty)
        c.feed(Data("\u{1B}[?1000h\u{1B}[?1006halpha beta gamma".utf8))
        XCTAssertTrue(c.reportsMouseClicks)
        XCTAssertTrue(c.reportTap(at: CGPoint(x: 4, y: 8)))
        XCTAssertEqual(box.text, "\u{1B}[<0;1;1M\u{1B}[<0;1;1m")
        box.writes.removeAll()
        XCTAssertTrue(c.reportTap(at: CGPoint(x: 8 * 5 + 3, y: 17 * 2 + 3)))
        XCTAssertEqual(box.text, "\u{1B}[<0;6;3M\u{1B}[<0;6;3m")
    }

    func testATapIsAClickOnlyWithoutASelection() {
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: false, reportsMouse: true), [.reportClick, .requestKeyboard])
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: true, reportsMouse: true), [.clearSelection])
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: true, reportsMouse: false), [.clearSelection])
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: false, reportsMouse: false), [.requestKeyboard])
        XCTAssertEqual(TouchPolicy.onTap(.touch, hasSelection: false), [.requestKeyboard])
    }
}
