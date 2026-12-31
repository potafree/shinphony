import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class KeyGoldenTests: XCTestCase {
    private static let modeSetup: [String: String] = [
        "default": "", "decckm": "\u{1B}[?1h", "deckpam": "\u{1B}=",
        "altscreen": "\u{1B}[?1049h", "lnm": "\u{1B}[20h", "modifyOtherKeys2": "\u{1B}[>4;2m",
    ]

    private static let keys: [String: (usage: Int, text: String)] = [
        "escape": (0x29, ""), "tab": (0x2B, ""), "enter": (0x28, ""), "backspace": (0x2A, ""),
        "space": (0x2C, " "), "arrowUp": (0x52, ""), "arrowDown": (0x51, ""), "arrowLeft": (0x50, ""),
        "arrowRight": (0x4F, ""), "home": (0x4A, ""), "end": (0x4D, ""), "insert": (0x49, ""),
        "delete": (0x4C, ""), "pageUp": (0x4B, ""), "pageDown": (0x4E, ""),
        "f1": (0x3A, ""), "f2": (0x3B, ""), "f3": (0x3C, ""), "f4": (0x3D, ""), "f5": (0x3E, ""),
        "f6": (0x3F, ""), "f7": (0x40, ""), "f8": (0x41, ""), "f9": (0x42, ""), "f10": (0x43, ""),
        "f11": (0x44, ""), "f12": (0x45, ""), "keyA": (0x04, "a"), "keyC": (0x06, "c"), "keyZ": (0x1D, "z"),
        "numpadEnter": (0x58, ""),
    ]

    func testEveryGoldenKeyThroughTheHardwarePathMatchesKeyDifferences() throws {
        let golden = try InputFixtures.golden()
        var differences: [String] = []
        var compared = 0
        for entry in try XCTUnwrap(golden["keys"] as? [[String: Any]]) {
            let name = entry["key"] as! String
            let (usage, text) = try XCTUnwrap(Self.keys[name])
            let outputs = entry["out"] as! [String?]
            for mods in 0 ..< 8 {
                let (controller, _, sent) = try makeInputController(cols: 80, rows: 24)
                controller.feed(Data(try XCTUnwrap(Self.modeSetup[entry["mode"] as! String]).utf8))
                let keyboard = TerminalKeyboard(controller: controller)
                let shift = mods & 1 != 0
                let typed = shift && !text.isEmpty ? text.uppercased() : text
                let key = HardwareKey.key(usage, typed, shift: shift, control: mods & 2 != 0, alt: mods & 4 != 0)
                if !keyboard.keyDown(key, at: 0), !typed.isEmpty {
                    controller.insertText(typed)
                }
                let ghostty = InputFixtures.hex(Array(sent.writes.reduce(Data(), +)))
                let xterm = outputs[mods]
                compared += 1
                let xtermEffective = xterm ?? (mods & 6 == 0 && !typed.isEmpty ? InputFixtures.hex(Array(typed.utf8)) : nil)
                if (xtermEffective ?? "") == ghostty { continue }
                let modNames = [shift ? "shift" : nil, mods & 2 != 0 ? "ctrl" : nil, mods & 4 != 0 ? "alt" : nil]
                    .compactMap { $0 }.joined(separator: "+")
                differences.append(
                    "\(entry["platform"]!) \(entry["mode"]!) \(name)\(modNames.isEmpty ? "" : "+\(modNames)"): xterm \(InputFixtures.show(xtermEffective)) ghostty \(InputFixtures.show(ghostty.isEmpty ? nil : ghostty))")
            }
        }
        XCTAssertEqual(compared, 2976)
        let expected = String(decoding: try InputFixtures.data("key_differences.txt"), as: UTF8.self)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", Self.keyDifferencesWithShiftedPrintablesTyped(expected))
    }

    static func keyDifferencesWithShiftedPrintablesTyped(_ keyDifferences: String) -> String {
        let shifted = try! NSRegularExpression(pattern: #"^(\w+) modifyOtherKeys2 (keyA|keyC|keyZ|space)\+shift(\+alt)?: xterm (.*) ghostty "\\e\[27;2;(\d+)~"$"#)
        var lines: [String] = []
        for line in keyDifferences.split(separator: "\n").map(String.init) {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = shifted.firstMatch(in: line, range: range) else {
                lines.append(line)
                continue
            }
            guard match.range(at: 3).location != NSNotFound else { continue }
            let code = Int(line[Range(match.range(at: 5), in: line)!])!
            let typed = String(UnicodeScalar(UInt8(code)))
            let head = line[..<line.range(of: " ghostty ")!.lowerBound]
            lines.append("\(head) ghostty \"\(typed)\"")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    func testEveryGoldenPasteThroughThePasteCommandMatchesPasteDifferences() throws {
        let golden = try InputFixtures.golden()
        var differences: [String] = []
        for entry in try XCTUnwrap(golden["paste"] as? [[String: Any]]) {
            let (controller, _, sent) = try makeInputController()
            let bracketed = entry["bracketed"] as! Bool
            if bracketed { controller.feed(Data("\u{1B}[?2004h".utf8)) }
            let keyboard = TerminalKeyboard(controller: controller)
            let text = String(decoding: InputFixtures.unhex(entry["in"] as! String), as: UTF8.self)
            keyboard.readPasteboard = { text }
            keyboard.perform(.paste)
            let ghostty = InputFixtures.hex(Array(sent.writes.reduce(Data(), +)))
            let xterm = entry["out"] as! String
            if xterm == ghostty { continue }
            differences.append("\(bracketed ? "bracketed" : "plain") \(InputFixtures.show(entry["in"] as? String)): xterm \(InputFixtures.show(xterm)) ghostty \(InputFixtures.show(ghostty))")
        }
        let expected = String(decoding: try InputFixtures.data("paste_differences.txt"), as: UTF8.self)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", expected)
    }
}
