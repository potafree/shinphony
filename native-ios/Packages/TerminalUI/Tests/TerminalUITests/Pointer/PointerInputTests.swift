import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

private func cell(_ col: Int, _ row: Int) -> CGPoint {
    CGPoint(x: Double(col) * 8 + 3, y: Double(row) * 17 + 5)
}

final class PointerWheelTests: XCTestCase {
    func testOnTheMainScreenTheWheelScrollsTheScrollback() throws {
        let (controller, _, sent) = try makeInputController()
        controller.feed(Data((1 ... 30).map { "line \($0)\r\n" }.joined().utf8))
        let pointer = TerminalPointer(controller: controller)
        XCTAssertEqual(pointer.wheel(deltaY: -40, at: cell(1, 1)), .scrollback(-40))
        XCTAssertEqual(pointer.wheel(deltaY: 12.5, at: cell(1, 1)), .scrollback(12.5))
        XCTAssertTrue(sent.isEmpty)
    }

    func testOnTheAlternateScreenTheWheelSendsArrowKeysPerLine() throws {
        let (controller, _, sent) = try makeInputController()
        controller.feed(Data("\u{1B}[?1049h".utf8))
        let pointer = TerminalPointer(controller: controller)
        let tick = WheelScrollDispatcher(lineHeight: 17).tickDistance
        XCTAssertEqual(pointer.wheel(deltaY: tick * 2 + 1, at: cell(0, 0)), .sent(2))
        XCTAssertEqual(sent.text, "\u{1B}[B\u{1B}[B")
        sent.clear()
        XCTAssertEqual(pointer.wheel(deltaY: tick, at: cell(0, 0)), .sent(1))
        XCTAssertEqual(sent.text, "\u{1B}[B")
        sent.clear()
        XCTAssertEqual(pointer.wheel(deltaY: -tick / 2, at: cell(0, 0)), .none)
        pointer.endWheel()
        XCTAssertEqual(pointer.wheel(deltaY: -tick, at: cell(0, 0)), .sent(-1))
        XCTAssertEqual(sent.text, "\u{1B}[A")
    }

    func testWhenTheProgramTracksTheMouseTheWheelSendsReportsAtThePointer() throws {
        let (controller, _, sent) = try makeInputController()
        controller.feed(Data("\u{1B}[?1049h\u{1B}[?1002h\u{1B}[?1006h".utf8))
        let pointer = TerminalPointer(controller: controller)
        let tick = WheelScrollDispatcher(lineHeight: 17).tickDistance
        XCTAssertEqual(pointer.wheel(deltaY: -tick * 3, at: cell(4, 2)), .sent(-3))
        XCTAssertEqual(sent.text, String(repeating: "\u{1B}[<64;5;3M", count: 3))
        sent.clear()
        pointer.isReadOnly = true
        XCTAssertEqual(pointer.wheel(deltaY: tick, at: cell(4, 2)), .none)
        XCTAssertTrue(sent.isEmpty)
    }
}

final class PointerClickTests: XCTestCase {
    func testMouseReportsFollowTrackingAndAreFalseWhenNotReported() throws {
        let (controller, _, sent) = try makeInputController()
        let pointer = TerminalPointer(controller: controller)
        XCTAssertEqual(pointer.press(.primary, at: cell(4, 2)), .focus)
        XCTAssertFalse(pointer.release(.primary, at: cell(4, 2)))
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(pointer.shape, .textBeam)
        controller.feed(Data("\u{1B}[?1000h\u{1B}[?1006h".utf8))
        XCTAssertEqual(pointer.shape, .arrow)
        XCTAssertEqual(pointer.press(.primary, at: cell(4, 2)), .reported)
        XCTAssertTrue(pointer.release(.primary, at: cell(4, 2)))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["\u{1B}[<0;5;3M", "\u{1B}[<0;5;3m"])
    }

    func testDragsAndHoverReportMotionOnlyInTheModesThatAskForIt() throws {
        let (controller, _, sent) = try makeInputController()
        let pointer = TerminalPointer(controller: controller)
        controller.feed(Data("\u{1B}[?1000h\u{1B}[?1006h".utf8))
        pointer.press(.primary, at: cell(1, 1))
        XCTAssertFalse(pointer.drag(to: cell(3, 1)))
        pointer.release(.primary, at: cell(3, 1))
        XCTAssertEqual(sent.writes.count, 2)
        sent.clear()
        controller.feed(Data("\u{1B}[?1002h".utf8))
        pointer.press(.primary, at: cell(1, 1))
        XCTAssertTrue(pointer.drag(to: cell(3, 1)))
        pointer.release(.primary, at: cell(3, 1))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) },
                       ["\u{1B}[<0;2;2M", "\u{1B}[<32;4;2M", "\u{1B}[<0;4;2m"])
        sent.clear()
        XCTAssertFalse(pointer.hover(at: cell(5, 1)))
        controller.feed(Data("\u{1B}[?1003h".utf8))
        XCTAssertTrue(pointer.hover(at: cell(5, 1)))
        XCTAssertEqual(sent.text, "\u{1B}[<35;6;2M")
    }

    func testARightClickOpensTheMenuUnlessTheProgramTracksTheMouse() throws {
        let (controller, _, sent) = try makeInputController()
        controller.feed(Data("hello".utf8))
        let pointer = TerminalPointer(controller: controller)
        XCTAssertEqual(pointer.press(.secondary, at: cell(2, 0)), .openMenu(cell(2, 0)))
        XCTAssertFalse(pointer.release(.secondary, at: cell(2, 0)))
        XCTAssertTrue(sent.isEmpty)
        controller.feed(Data("\u{1B}[?1000h\u{1B}[?1006h".utf8))
        XCTAssertEqual(pointer.press(.secondary, at: cell(2, 0)), .reported)
        XCTAssertTrue(pointer.release(.secondary, at: cell(2, 0)))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["\u{1B}[<2;3;1M", "\u{1B}[<2;3;1m"])
    }

    func testAPointerDragSelectsCharacters() throws {
        let (controller, terminal, sent) = try makeInputController()
        controller.feed(Data("alpha beta gamma".utf8))
        let pointer = TerminalPointer(controller: controller)
        XCTAssertEqual(pointer.press(.primary, at: cell(6, 0)), .focus)
        XCTAssertTrue(pointer.drag(to: CGPoint(x: 8 * 10, y: 5)))
        XCTAssertFalse(pointer.release(.primary, at: CGPoint(x: 8 * 10, y: 5)))
        XCTAssertEqual(try terminal.selectedText(), "beta")
        XCTAssertTrue(controller.hasSelection)
        XCTAssertTrue(sent.isEmpty)
        pointer.press(.primary, at: cell(1, 0))
        pointer.release(.primary, at: cell(1, 0))
        XCTAssertFalse(controller.hasSelection)
    }

    func testMouseReportsBypassTheLatchedModifiersAndKeysStillUseThem() throws {
        let (controller, _, sent) = try makeInputController()
        controller.feed(Data("\u{1B}[?1000h\u{1B}[?1006h".utf8))
        let pointer = TerminalPointer(controller: controller)
        let keyboard = TerminalKeyboard(controller: controller)
        controller.pressKeyBar(.ctrl)
        XCTAssertEqual(pointer.press(.primary, at: cell(0, 0)), .reported)
        XCTAssertTrue(pointer.release(.primary, at: cell(0, 0)))
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["\u{1B}[<0;1;1M", "\u{1B}[<0;1;1m"])
        XCTAssertEqual(controller.latchedModifiers, .control)
        sent.clear()
        XCTAssertTrue(keyboard.keyDown(.key(HID.up), at: 0))
        controller.insertText("x")
        XCTAssertEqual(sent.writes.map { String(decoding: $0, as: UTF8.self) }, ["\u{1B}[1;5A", "x"])
    }

    func testReadOnlySendsNothingButSelectionStillWorks() throws {
        let (controller, terminal, sent) = try makeInputController()
        controller.feed(Data("\u{1B}[?1000h\u{1B}[?1006halpha beta".utf8))
        let pointer = TerminalPointer(controller: controller)
        let keyboard = TerminalKeyboard(controller: controller)
        pointer.isReadOnly = true
        keyboard.isReadOnly = true
        keyboard.keyDown(.key(HID.up), at: 0)
        XCTAssertEqual(pointer.press(.primary, at: cell(0, 0)), .focus)
        XCTAssertTrue(pointer.drag(to: CGPoint(x: 8 * 5, y: 5)))
        pointer.release(.primary, at: CGPoint(x: 8 * 5, y: 5))
        XCTAssertEqual(pointer.press(.secondary, at: cell(0, 0)), .openMenu(cell(0, 0)))
        XCTAssertFalse(pointer.hover(at: cell(2, 0)))
        XCTAssertTrue(sent.isEmpty)
        XCTAssertEqual(try terminal.selectedText(), "alpha")
    }
}

final class PointerMouseGoldenTests: XCTestCase {
    private static let setup: [String: String] = [
        "x10": "\u{1B}[?9h", "normal": "\u{1B}[?1000h", "button": "\u{1B}[?1002h",
        "any": "\u{1B}[?1003h", "normal_sgr": "\u{1B}[?1000h\u{1B}[?1006h",
        "button_sgr": "\u{1B}[?1002h\u{1B}[?1006h", "normal_utf8": "\u{1B}[?1000h\u{1B}[?1005h",
        "normal_urxvt": "\u{1B}[?1000h\u{1B}[?1015h",
    ]

    private static let buttons: [String: MouseButton] = [
        "left": .left, "middle": .middle, "right": .right,
        "wheelUp": .wheelUp, "wheelDown": .wheelDown, "wheelLeft": .wheelLeft, "wheelRight": .wheelRight,
    ]

    func testEveryGoldenMouseCaseThroughThePointerMatchesMouseDifferences() throws {
        let golden = try InputFixtures.golden()
        var differences: [String] = []
        var compared = 0
        for entry in try XCTUnwrap(golden["mouse"] as? [[String: Any]]) {
            let (controller, _, _) = try makeInputController(cols: 200, rows: 50)
            controller.feed(Data(try XCTUnwrap(Self.setup[entry["mode"] as! String]).utf8))
            let pointer = TerminalPointer(controller: controller)
            let down = entry["state"] as! String == "down"
            let point = CGPoint(x: Double(entry["x"] as! Int) * 8 + 4, y: Double(entry["y"] as! Int) * 17 + 8)
            let bytes = pointer.report(try XCTUnwrap(Self.buttons[entry["button"] as! String]),
                                       down ? .press : .release, at: point)
            compared += 1
            let ghostty = InputFixtures.hex(bytes)
            let xterm = entry["out"] as? String
            if (xterm ?? "") == ghostty { continue }
            differences.append(
                "\(entry["mode"]!) \(entry["button"]!) \(entry["state"]!) at \(entry["x"]!),\(entry["y"]!): xterm \(InputFixtures.show(xterm)) ghostty \(InputFixtures.show(ghostty))")
        }
        XCTAssertGreaterThan(compared, 0)
        let expected = String(decoding: try InputFixtures.data("mouse_differences.txt"), as: UTF8.self)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", expected)
    }

    func testNoMouseReportWithoutTracking() throws {
        let (controller, _, sent) = try makeInputController()
        let pointer = TerminalPointer(controller: controller)
        XCTAssertEqual(pointer.report(.left, .press, at: cell(1, 1)), [])
        XCTAssertNotEqual(pointer.press(.primary, at: cell(1, 1)), .reported)
        XCTAssertTrue(sent.isEmpty)
    }

    func testX10AndUTF8RowsAreOneBasedLikeTheColumns() throws {
        for mode in ["\u{1B}[?1000h", "\u{1B}[?1000h\u{1B}[?1005h"] {
            let (controller, _, _) = try makeInputController()
            controller.feed(Data(mode.utf8))
            let pointer = TerminalPointer(controller: controller)
            XCTAssertEqual(pointer.report(.left, .press, at: cell(0, 0)), Array("\u{1B}[M !!".utf8))
        }
    }
}
