import CoreGraphics
import Foundation
import TerminalCore
import XCTest
@testable import TerminalUI

final class SentBytes {
    var writes: [Data] = []
    var text: String { String(decoding: writes.reduce(Data(), +), as: UTF8.self) }
    var isEmpty: Bool { writes.isEmpty }
    func clear() { writes.removeAll() }
}

enum InputFixtures {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0 ..< 6 { url = url.deletingLastPathComponent() }
        return url
    }()

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: repoRoot.appendingPathComponent("fixtures/ghostty_vt/\(name)"))
    }

    static func golden() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: data("xterm_golden.json")) as? [String: Any])
    }

    static func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }

    static func unhex(_ value: String) -> [UInt8] {
        var out: [UInt8] = []
        var index = value.startIndex
        while index < value.endIndex {
            let next = value.index(index, offsetBy: 2)
            out.append(UInt8(value[index ..< next], radix: 16)!)
            index = next
        }
        return out
    }

    static func show(_ hexBytes: String?) -> String {
        guard let hexBytes, !hexBytes.isEmpty else { return "none" }
        var out = "\""
        for byte in unhex(hexBytes) {
            if byte == 0x1B {
                out += "\\e"
            } else if byte < 0x20 || byte >= 0x7F || byte == 0x22 || byte == 0x5C {
                out += "\\x" + String(format: "%02x", byte)
            } else {
                out.append(Character(UnicodeScalar(byte)))
            }
        }
        return out + "\""
    }
}

enum HID {
    static let a = 0x04, b = 0x05, c = 0x06, k = 0x0E, n = 0x11, t = 0x17, v = 0x19, w = 0x1A
    static let digit1 = 0x1E, enter = 0x28, escape = 0x29, backspace = 0x2A, tab = 0x2B, space = 0x2C
    static let bracketLeft = 0x2F, backslash = 0x31, comma = 0x36
    static let pageUp = 0x4B, delete = 0x4C, pageDown = 0x4E
    static let right = 0x4F, left = 0x50, down = 0x51, up = 0x52
    static let leftControl = 0xE0, leftShift = 0xE1, leftAlt = 0xE2, leftGUI = 0xE3
    static let unknown = 0x99
}

extension HardwareKey {
    static func key(_ usage: Int, _ characters: String = "", shift: Bool = false, control: Bool = false,
                    alt: Bool = false, command: Bool = false) -> HardwareKey {
        var flags = 0
        if shift { flags |= HardwareKey.shiftFlag }
        if control { flags |= HardwareKey.controlFlag }
        if alt { flags |= HardwareKey.alternateFlag }
        if command { flags |= HardwareKey.commandFlag }
        return HardwareKey(hidUsage: usage, modifierFlags: flags, characters: characters)
    }
}

func makeInputController(cols: Int = 20, rows: Int = 5) throws -> (TerminalController, Terminal, SentBytes) {
    let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
    let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
    _ = controller.layout(viewSize: CGSize(width: Double(cols) * 8, height: Double(rows) * 17))
    let sent = SentBytes()
    controller.onSend = { sent.writes.append($0) }
    return (controller, terminal, sent)
}
