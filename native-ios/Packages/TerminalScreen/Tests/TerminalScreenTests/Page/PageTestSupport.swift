import CoreGraphics
import Foundation
import TerminalCore
import TerminalUI
import XCTest

enum KeyFixtures {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/ghostty_vt").path) {
                return url
            }
        }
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

    static let modeSetup: [String: String] = [
        "default": "", "decckm": "\u{1B}[?1h", "deckpam": "\u{1B}=",
        "altscreen": "\u{1B}[?1049h", "lnm": "\u{1B}[20h", "modifyOtherKeys2": "\u{1B}[>4;2m",
    ]
}

final class SentBytes {
    var writes: [Data] = []
    var bytes: [UInt8] { Array(writes.reduce(Data(), +)) }
}

@MainActor
func makeController(cols: Int = 20, rows: Int = 5) throws -> TerminalController {
    let terminal = try Terminal(cols: cols, rows: rows, cellWidth: 16, cellHeight: 34, scrollbackLines: 1000)
    let controller = try TerminalController(terminal: terminal, cellPixelWidth: 16, cellPixelHeight: 34, scale: 2)
    _ = controller.layout(viewSize: CGSize(width: Double(cols) * 8, height: Double(rows) * 17))
    return controller
}
