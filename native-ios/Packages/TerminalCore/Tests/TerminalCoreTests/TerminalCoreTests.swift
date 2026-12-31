import Compression
import Foundation
import XCTest
@testable import TerminalCore

// SP-02 red tests, ported from packages/ghostty_vt/test/{terminal,model,
// model_2c,input}_test.dart, flutter_test/ghostty_query_replies_test.dart and
// flutter_test/ghostty_safety_test.dart (constructor fault injection).
// Fixtures are read by relative path from the repository, never copied.

enum Fixtures {
    static let repoRoot: URL = {
        // Tests/TerminalCoreTests/TernimalCoreTests.swift -> repo root is
        // five directories above this file's directory.
        var url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0 ..< 5 { url = url.deletingLastPathComponent() }
        return url
    }()

    static func fixturesDir() -> URL {
        repoRoot.appendingPathComponent("fixtures/ghostty_vt")
    }

    static func data(_ name: String) throws -> Data {
        try Data(contentsOf: fixturesDir().appendingPathComponent(name))
    }

    static func golden() throws -> [String: Any] {
        let raw = try data("xterm_golden.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: raw) as? [String: Any])
    }
}

func unhex(_ hex: String) -> [UInt8] {
    var out: [UInt8] = []
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        out.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return out
}

func hexString(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02x", $0) }.joined()
}

/// Bytes as readable text: ESC as \e, other controls/non-ASCII as \xHH
/// (mirrors `show` in input_test.dart).
func showBytes(_ hexBytes: String?) -> String {
    guard let hexBytes else { return "none" }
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
    out += "\""
    return out
}

func showBytes(_ bytes: [UInt8]?) -> String {
    guard let bytes, !bytes.isEmpty else { return "none" }
    return showBytes(hexString(bytes))
}

// MARK: - PNG fixture builder (mirrors makePng in terminal_test.dart)

func crc32(_ bytes: [UInt8]) -> UInt32 {
    var crc: UInt32 = 0xFFFF_FFFF
    for byte in bytes {
        crc ^= UInt32(byte)
        for _ in 0 ..< 8 {
            crc = (crc & 1) != 0 ? (crc >> 1) ^ 0xEDB8_8320 : crc >> 1
        }
    }
    return crc ^ 0xFFFF_FFFF
}

func uint32be(_ value: Int) -> [UInt8] {
    [(value >> 24) & 0xFF, (value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF]
        .map { UInt8($0) }
}

func makePng(width: Int, height: Int, rgba: (Int, Int) -> UInt32) -> [UInt8] {
    var raw: [UInt8] = []
    for y in 0 ..< height {
        raw.append(0) // filter: none
        for x in 0 ..< width {
            let colour = rgba(x, y) // ARGB
            raw += [UInt8((colour >> 16) & 0xFF), UInt8((colour >> 8) & 0xFF),
                    UInt8(colour & 0xFF), UInt8((colour >> 24) & 0xFF)]
        }
    }
    // Apple's COMPRESSION_ZLIB is raw DEFLATE; wrap it in a real zlib
    // header + adler32 so the fixture is a spec PNG like a program sends.
    let deflated = raw.withUnsafeBytes { src -> [UInt8] in
        var dst = [UInt8](repeating: 0, count: raw.count + 4096)
        let written = dst.withUnsafeMutableBytes { d in
            compression_encode_buffer(d.baseAddress!, d.count, src.baseAddress!, src.count, nil, COMPRESSION_ZLIB)
        }
        return Array(dst.prefix(written))
    }
    var adlerA: UInt32 = 1
    var adlerB: UInt32 = 0
    for byte in raw {
        adlerA = (adlerA + UInt32(byte)) % 65521
        adlerB = (adlerB + adlerA) % 65521
    }
    let adler = (adlerB << 16) | adlerA
    let compressed = [UInt8(0x78), UInt8(0x9C)] + deflated
        + [UInt8((adler >> 24) & 0xFF), UInt8((adler >> 16) & 0xFF), UInt8((adler >> 8) & 0xFF), UInt8(adler & 0xFF)]
    var out: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    func chunk(_ type: String, _ payload: [UInt8]) {
        out += uint32be(payload.count)
        out += Array(type.utf8)
        out += payload
        out += uint32be(Int(crc32(Array(type.utf8) + payload)))
    }
    chunk("IHDR", uint32be(width) + uint32be(height) + [8, 6, 0, 0, 0])
    chunk("IDAT", compressed)
    chunk("IEND", [])
    return out
}

func kittyPngApc(_ png: [UInt8], imageId: Int, columns: Int = 0) -> String {
    // Mirrors kittyPngApc in packages/ghostty_vt/lib/src/png.dart.
    let encoded = Data(png).base64EncodedString()
    let chunkSize = 4096
    var result = ""
    var offset = encoded.startIndex
    var first = true
    while offset < encoded.endIndex {
        let end = encoded.index(offset, offsetBy: chunkSize, limitedBy: encoded.endIndex) ?? encoded.endIndex
        var controls: [String] = []
        if first {
            controls += ["a=T", "f=100", "q=2", "i=\(imageId)"]
            if columns > 0 { controls.append("c=\(columns)") }
        }
        controls.append("m=\(end < encoded.endIndex ? 1 : 0)")
        result += "\u{1B}_G\(controls.joined(separator: ","));\(encoded[offset ..< end])\u{1B}\\"
        offset = end
        first = false
    }
    return result
}

final class TerminalCoreTests: XCTestCase {
    // MARK: terminal_test.dart — basic parsing / render state

    func testParsesTextIntoRenderCells() throws {
        let terminal = try Terminal(cols: 20, rows: 4)
        defer { terminal.close() }
        terminal.writeString("hi \u{1B}[1;32mbold\u{1B}[0m")
        let state = terminal.renderState
        _ = try state.update(terminal)
        let rows = state.readRows()
        XCTAssertFalse(rows.isEmpty)
        let text = rows[0].prefix(8).map { $0.graphemes.isEmpty ? " " : $0.graphemes }.joined()
        XCTAssertTrue(text.hasPrefix("hi bold"), text)
        XCTAssertTrue(rows[0][4].bold)
    }

    func testWideCharactersAdvanceTwoCells() throws {
        let terminal = try Terminal(cols: 10, rows: 2)
        defer { terminal.close() }
        terminal.writeString("漢字")
        let state = terminal.renderState
        _ = try state.update(terminal)
        let row = state.readRows().first!
        XCTAssertEqual(row[0].graphemes, "漢")
        XCTAssertEqual(row[0].cellWidth, 2)
        XCTAssertEqual(row[1].cellWidth, 2)
        XCTAssertTrue(row[1].graphemes.isEmpty)
        XCTAssertEqual(row[2].graphemes, "字")
    }

    func testCursorGettersReportActiveAreaNotViewport() throws {
        let terminal = try Terminal(cols: 20, rows: 4)
        defer { terminal.close() }
        terminal.writeString("one\r\ntwo\r\nthree")
        XCTAssertEqual(terminal.cursorX, 5)
        XCTAssertEqual(terminal.cursorY, 2)
        terminal.scrollToTop()
        XCTAssertEqual(terminal.cursorY, 2)
    }

    func testScrollbackScrollsViewport() throws {
        let terminal = try Terminal(cols: 20, rows: 5, scrollbackBytes: 1 << 20)
        defer { terminal.close() }
        for line in 0 ..< 100 {
            terminal.writeString("line \(line)\r\n")
        }
        XCTAssertGreaterThan(terminal.scrollbar().total, 5)
        terminal.scrollToTop()
        XCTAssertEqual(terminal.scrollbar().offset, 0)
        terminal.scrollToBottom()
        XCTAssertGreaterThan(terminal.scrollbar().offset, 0)
    }

    func testSizeReportsAnswerFromCellPixelsAndGrid() throws {
        let terminal = try Terminal(cols: 40, rows: 10, cellWidth: 9, cellHeight: 18)
        defer { terminal.close() }
        var replies: [String] = []
        terminal.setWritePty { replies.append(String(decoding: $0, as: UTF8.self)) }
        terminal.writeString("\u{1B}[16t")
        XCTAssertTrue(replies.isEmpty, "no size effect yet")
        terminal.setSizeReport()
        terminal.writeString("\u{1B}[16t")
        XCTAssertEqual(replies, ["\u{1B}[6;18;9t"])
        terminal.setSizeReport(false)
        try terminal.setCellSize(width: 10, height: 20)
        terminal.setSizeReport()
        terminal.writeString("\u{1B}[14t")
        XCTAssertEqual(replies.last, "\u{1B}[4;\(10 * 20);\(40 * 10)t")
    }

    func testLoadsPinnedLibraryVersion() {
        XCTAssertEqual(Terminal.libraryVersion(), "1.0.0")
    }

    // MARK: model_test.dart — golden text fixtures (解析对齐 vs xterm_golden.json)

    func testGoldenTextFixturesMatchXtermExactly() throws {
        let golden = try Fixtures.golden()
        let separators = (golden["wordSeparators"] as! [Int]).map { UInt32($0) }
        let textFixtures = golden["text"] as! [String: Any]
        var differences: [String] = []
        for name in textFixtures.keys.sorted() {
            let fixture = textFixtures[name] as! [String: Any]
            let terminal = try Terminal(cols: fixture["cols"] as! Int, rows: fixture["rows"] as! Int)
            defer { terminal.close() }
            terminal.wordBoundaries = separators
            terminal.write(unhex(fixture["input"] as! String))

            let expectedRows = fixture["rowsText"] as! [String]
            let expectedWrapped = fixture["wrapped"] as! [Bool]
            if terminal.totalRows != expectedRows.count {
                differences.append("\(name): totalRows \(terminal.totalRows) != \(expectedRows.count)")
            }
            for row in 0 ..< min(expectedRows.count, terminal.totalRows) {
                let actual = try terminal.rowText(row)
                if actual != expectedRows[row] {
                    differences.append("\(name) row \(row): got \(actual.debugDescription) want \(expectedRows[row].debugDescription)")
                }
                if terminal.rowIsWrapContinuation(row) != expectedWrapped[row] {
                    differences.append("\(name) row \(row): wrapped flag differs")
                }
            }
            let expectedAll = (fixture["all"] as! String)
                .replacingOccurrences(of: "\n+$", with: "", options: .regularExpression)
            let actualAll = try terminal.text(nil, unwrap: true, trim: false)
            if actualAll != expectedAll {
                differences.append("\(name): all got \(actualAll.debugDescription) want \(expectedAll.debugDescription)")
            }
            let cursor = fixture["cursor"] as! [Int]
            if terminal.cursorX != cursor[0] || terminal.cursorY != cursor[1] {
                differences.append("\(name): cursor (\(terminal.cursorX),\(terminal.cursorY)) want (\(cursor[0]),\(cursor[1]))")
            }
        }
        XCTAssertEqual(differences, [], "解析对齐差异必须为 0")
    }

    func testGoldenTrimUnwrapAndWideRange() throws {
        let golden = try Fixtures.golden()
        let separators = (golden["wordSeparators"] as! [Int]).map { UInt32($0) }
        func fixtureTerminal(_ name: String) throws -> Terminal {
            let fixture = (golden["text"] as! [String: Any])[name] as! [String: Any]
            let terminal = try Terminal(cols: fixture["cols"] as! Int, rows: fixture["rows"] as! Int)
            terminal.wordBoundaries = separators
            terminal.write(unhex(fixture["input"] as! String))
            return terminal
        }
        let trailing = try fixtureTerminal("trailing")
        defer { trailing.close() }
        XCTAssertEqual(try trailing.text(), "ab\ncd     x")
        XCTAssertEqual(try trailing.text(nil, unwrap: true, trim: false), "ab   \ncd     x")

        let wrapped = try fixtureTerminal("wrapped")
        defer { wrapped.close() }
        XCTAssertEqual(try wrapped.text(nil, unwrap: false), "abcdefghij\nklmnopqrst\nuvwxyz0123\nnext")

        let wide = try fixtureTerminal("wide")
        defer { wide.close() }
        XCTAssertEqual(try wide.text(SelectionRange(start: CellPos(col: 1, row: 0), end: CellPos(col: 6, row: 0))), "中文 te")
        XCTAssertEqual(try wide.text(SelectionRange(start: CellPos(col: 0, row: 1), end: CellPos(col: 3, row: 1))), "ab中")
    }

    // MARK: terminal_test.dart — six .bin fixtures, bulk vs per-cell oracle

    func testBinFixturesBulkMatchesPerCell() throws {
        let names = ["agent_stream", "cjk_emoji", "htop_10s", "kitty_image", "kitty_icat", "vim_edit"]
        installPngDecoder()
        for name in names {
            let bytes = [UInt8](try Fixtures.data("\(name).bin"))
            func open() throws -> Terminal {
                try Terminal(cols: 100, rows: 40, kittyImageStorageBytes: 8 << 20, scrollbackLines: 1000)
            }
            let oracle = try open()
            let bulk = try open()
            defer {
                oracle.close(); bulk.close()
            }
            oracle.write(bytes)
            bulk.write(bytes)
            _ = try oracle.renderState.update(oracle)
            _ = try bulk.renderState.update(bulk)
            func fingerprint(_ state: RenderState, bulkPath: Bool) -> [String] {
                let rows = bulkPath ? state.readRowsBulk() : state.readRows()
                return rows.map { row in
                    row.map { cell in
                        "\(cell.graphemes)\u{1}\(cell.cellWidth)\u{1}\(String(cell.foreground, radix: 16))\u{1}\(String(cell.background, radix: 16))\u{1}\(cell.bold ? 1 : 0)\(cell.italic ? 1 : 0)\(cell.underline ? 1 : 0)\(cell.strike ? 1 : 0)\(cell.faint ? 1 : 0)\(cell.reverse ? 1 : 0)\(cell.invisible ? 1 : 0)"
                    }.joined()
                }
            }
            let expected = fingerprint(oracle.renderState, bulkPath: false)
            let actual = fingerprint(bulk.renderState, bulkPath: true)
            XCTAssertEqual(actual.count, expected.count, "\(name): row count")
            let mismatches = zip(actual, expected).filter { $0 != $1 }.count
            XCTAssertEqual(mismatches, 0, "\(name): \(mismatches) rows differ")
            XCTAssertTrue(expected.contains { !$0.replacingOccurrences(of: "\u{1}", with: "").isEmpty },
                          "\(name): grid text must be non-empty")
        }
    }

    func testCellLayoutComesFromLibraryManifest() {
        let layout = CellLayout.shared
        XCTAssertEqual(layout.tagMask, 3)
        XCTAssertEqual(layout.codepointMask, 0x1FFFFF)
        XCTAssertEqual(layout.codepointTag, 0)
        XCTAssertEqual(layout.wide, 1)
        XCTAssertTrue(CellLayout.shared === layout)
    }

    // MARK: input_test.dart — encoding differences vs xterm golden

    func testKeyDifferencesFileMatches() throws {
        let golden = try Fixtures.golden()
        let modeSetup: [String: String] = [
            "default": "", "decckm": "\u{1B}[?1h", "deckpam": "\u{1B}=",
            "altscreen": "\u{1B}[?1049h", "lnm": "\u{1B}[20h", "modifyOtherKeys2": "\u{1B}[>4;2m",
        ]
        let keyMap: [String: (KeyCode, String, UInt32)] = [
            "escape": (.escape, "", 0), "tab": (.tab, "", 0), "enter": (.enter, "", 0),
            "backspace": (.backspace, "", 0), "space": (.space, " ", 0x20),
            "arrowUp": (.arrowUp, "", 0), "arrowDown": (.arrowDown, "", 0),
            "arrowLeft": (.arrowLeft, "", 0), "arrowRight": (.arrowRight, "", 0),
            "home": (.home, "", 0), "end": (.end, "", 0), "insert": (.insert, "", 0),
            "delete": (.delete, "", 0), "pageUp": (.pageUp, "", 0), "pageDown": (.pageDown, "", 0),
            "f1": (.f1, "", 0), "f2": (.f2, "", 0), "f3": (.f3, "", 0), "f4": (.f4, "", 0),
            "f5": (.f5, "", 0), "f6": (.f6, "", 0), "f7": (.f7, "", 0), "f8": (.f8, "", 0),
            "f9": (.f9, "", 0), "f10": (.f10, "", 0), "f11": (.f11, "", 0), "f12": (.f12, "", 0),
            "keyA": (.a, "a", 0x61), "keyC": (.c, "c", 0x63), "keyZ": (.z, "z", 0x7A),
            "numpadEnter": (.numpadEnter, "", 0),
        ]
        let encoder = try KeyEncoder()
        defer { encoder.close() }
        var differences: [String] = []
        var compared = 0
        for entry in golden["keys"] as! [[String: Any]] {
            let (key, text, unshifted) = keyMap[entry["key"] as! String]!
            let terminal = try Terminal(cols: 80, rows: 24)
            terminal.writeString(modeSetup[entry["mode"] as! String]!)
            try encoder.sync(from: terminal)
            terminal.close()
            let outputs = entry["out"] as! [String?]
            for mods in 0 ..< 8 {
                let shift = mods & 1 != 0
                let typed = shift && !text.isEmpty ? text.uppercased() : text
                var keyMods: KeyMods = []
                if shift { keyMods.insert(.shift) }
                if mods & 2 != 0 { keyMods.insert(.control) }
                if mods & 4 != 0 { keyMods.insert(.alt) }
                let ghostty = hexString(try encoder.encode(key, mods: keyMods, text: typed, unshifted: unshifted))
                let xterm = outputs[mods]
                compared += 1
                let xtermEffective = xterm ?? (mods & 6 == 0 && !typed.isEmpty ? hexString(Array(typed.utf8)) : nil)
                if (xtermEffective ?? "") == ghostty { continue }
                let modNames = [shift ? "shift" : nil, mods & 2 != 0 ? "ctrl" : nil, mods & 4 != 0 ? "alt" : nil]
                    .compactMap { $0 }.joined(separator: "+")
                differences.append(
                    "\(entry["platform"]!) \(entry["mode"]!) \(entry["key"]!)\(modNames.isEmpty ? "" : "+\(modNames)"): xterm \(showBytes(xtermEffective)) ghostty \(showBytes(ghostty.isEmpty ? nil : ghostty))")
            }
        }
        XCTAssertEqual(compared, 2976)
        let expected = try String(contentsOf: Fixtures.fixturesDir().appendingPathComponent("key_differences.txt"), encoding: .utf8)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", expected,
                       "key_differences.txt 逐行通过（UPDATE_DIFFERENCES=1 等价重写须先审 diff）")
    }

    func testMouseDifferencesFileMatches() throws {
        let golden = try Fixtures.golden()
        let cellWidth = 10, cellHeight = 20
        let encoder = try MouseEncoder()
        defer { encoder.close() }
        try encoder.setSize(screenWidth: 200 * cellWidth, screenHeight: 50 * cellHeight,
                            cellWidth: cellWidth, cellHeight: cellHeight)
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
        for entry in golden["mouse"] as! [[String: Any]] {
            let terminal = try Terminal(cols: 200, rows: 50)
            terminal.writeString(setup[entry["mode"] as! String]!)
            try encoder.sync(from: terminal)
            encoder.anyButtonPressed = false
            terminal.close()
            let down = entry["state"] as! String == "down"
            let ghostty = hexString(try encoder.encode(
                action: down ? .press : .release, button: buttons[entry["button"] as! String],
                x: Double(entry["x"] as! Int) * Double(cellWidth) + Double(cellWidth) / 2,
                y: Double(entry["y"] as! Int) * Double(cellHeight) + Double(cellHeight) / 2))
            let xterm = entry["out"] as? String
            if (xterm ?? "") == ghostty { continue }
            differences.append(
                "\(entry["mode"]!) \(entry["button"]!) \(entry["state"]!) at \(entry["x"]!),\(entry["y"]!): xterm \(showBytes(xterm)) ghostty \(showBytes(ghostty.isEmpty ? nil : ghostty))")
        }
        let expected = try String(contentsOf: Fixtures.fixturesDir().appendingPathComponent("mouse_differences.txt"), encoding: .utf8)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", expected, "mouse_differences.txt 逐行通过")
    }

    func testPasteDifferencesSafetyAndWrapper() throws {
        let golden = try Fixtures.golden()
        var differences: [String] = []
        for entry in golden["paste"] as! [[String: Any]] {
            let text = String(decoding: unhex(entry["in"] as! String), as: UTF8.self)
            let bracketed = entry["bracketed"] as! Bool
            let ghostty = hexString(try encodePaste(text, bracketed: bracketed))
            let xterm = entry["out"] as? String
            if (xterm ?? "") == ghostty { continue }
            let inHex = entry["in"] as! String
            differences.append(
                "\(bracketed ? "bracketed" : "plain") \(showBytes(inHex)): xterm \(showBytes(xterm)) ghostty \(showBytes(ghostty))")
        }
        let expected = try String(contentsOf: Fixtures.fixturesDir().appendingPathComponent("paste_differences.txt"), encoding: .utf8)
        XCTAssertEqual(differences.joined(separator: "\n") + "\n", expected, "paste_differences.txt 逐行通过")

        XCTAssertTrue(isPasteSafe("ls -la"))
        XCTAssertFalse(isPasteSafe("rm -rf x\n"))
        XCTAssertFalse(isPasteSafe("a\u{1B}[201~b"))
        XCTAssertEqual(String(decoding: try encodePaste("a\nb", bracketed: true), as: UTF8.self),
                       "\u{1B}[200~a\nb\u{1B}[201~")
        XCTAssertTrue(try encodePaste("", bracketed: false).isEmpty)
    }

    func testModifyOtherKeysFollowsTerminalThroughSync() throws {
        let encoder = try KeyEncoder()
        defer { encoder.close() }
        func keys(_ setup: String) throws -> String {
            let terminal = try Terminal(cols: 80, rows: 24)
            defer { terminal.close() }
            terminal.writeString(setup)
            try encoder.sync(from: terminal)
            func encode(_ key: KeyCode, _ mods: KeyMods, _ text: String = "", _ unshifted: UInt32 = 0) throws -> String {
                String(decoding: try encoder.encode(key, mods: mods, text: text, unshifted: unshifted), as: UTF8.self)
            }
            return [try encode(.a, [.control], "a", 0x61), try encode(.enter, [.shift]), try encode(.enter, [.alt])]
                .joined(separator: " | ")
        }
        let off = "\u{1} | \u{1B}[27;2;13~ | \u{1B}\r"
        XCTAssertEqual(try keys(""), off)
        XCTAssertEqual(try keys("\u{1B}[>4;2m"), "\u{1B}[27;5;97~ | \u{1B}[27;2;13~ | \u{1B}[27;3;13~")
        for reset in ["\u{1B}[>4;0m", "\u{1B}[>4m", "\u{1B}c"] {
            XCTAssertEqual(try keys("\u{1B}[>4;2m\(reset)"), off, reset.debugDescription)
        }
    }

    func testEncoderConfigureWithoutTerminal() throws {
        let keys = try KeyEncoder()
        defer { keys.close() }
        func up() throws -> String { String(decoding: try keys.encode(.arrowUp), as: UTF8.self) }
        func ctrlA() throws -> String {
            String(decoding: try keys.encode(.a, mods: [.control], text: "a", unshifted: 0x61), as: UTF8.self)
        }
        XCTAssertEqual(try up(), "\u{1B}[A")
        try keys.configure(cursorKeyApplication: true, modifyOtherKeys: true)
        XCTAssertEqual(try up(), "\u{1B}OA")
        XCTAssertEqual(try ctrlA(), "\u{1B}[27;5;97~")
        try keys.configure(cursorKeyApplication: false, modifyOtherKeys: false)
        XCTAssertEqual(try up(), "\u{1B}[A")
        XCTAssertEqual(try ctrlA(), "\u{1}")

        let mouse = try MouseEncoder()
        defer { mouse.close() }
        try mouse.setSize(screenWidth: 800, screenHeight: 400, cellWidth: 10, cellHeight: 20)
        func press() throws -> String {
            String(decoding: try mouse.encode(action: .press, button: .left, x: 45, y: 50), as: UTF8.self)
        }
        XCTAssertEqual(try press(), "")
        try mouse.configure(tracking: .normal, format: .sgr)
        XCTAssertEqual(try press(), "\u{1B}[<0;5;3M")
        try mouse.configure(tracking: .none, format: .sgr)
        XCTAssertEqual(try press(), "")
    }

    // MARK: flutter_test/ghostty_query_replies_test.dart — 7 cases

    private func engineTerminal() throws -> (Terminal, () -> [String]) {
        let terminal = try Terminal(cols: 80, rows: 24)
        var replies: [String] = []
        terminal.setWritePty { replies.append(String(decoding: $0, as: UTF8.self)) }
        try terminal.setDeviceAttributes(conformanceLevel: 1, features: [2])
        terminal.setSizeReport()
        return (terminal, { replies })
    }

    func testQueryTmuxAttachGetsOneAnswerPerQuery() throws {
        let (terminal, replies) = try engineTerminal()
        defer { terminal.close() }
        terminal.writeString(
            "\u{1B}[?1049h\u{1B}[H\u{1B}[2J\u{1B}[?25l\u{1B}[c\u{1B}[>c\u{1B}[>q\u{1B}]10;?\u{1B}\\\u{1B}]11;?\u{1B}\\\u{1B}[?2004h\u{1B}[?25h")
        XCTAssertEqual(replies(), ["\u{1B}[?1;2c", "\u{1B}[>0;0;0c", "\u{1B}P>|libghostty\u{1B}\\"])
    }

    func testQueryXtermImplementedRepliesOnce() throws {
        let xtermReplies: [String: [String]] = [
            "\u{1B}[c": ["\u{1B}[?1;2c"], "\u{1B}[0c": ["\u{1B}[?1;2c"],
            "\u{1B}[>c": ["\u{1B}[>0;0;0c"], "\u{1B}[>0c": ["\u{1B}[>0;0;0c"],
            "\u{1B}[=c": ["\u{1B}P!|00000000\u{1B}\\"],
            "\u{1B}[5n": ["\u{1B}[0n"], "\u{1B}[6n": ["\u{1B}[1;1R"],
            "\u{1B}[18t": ["\u{1B}[8;24;80t"],
        ]
        for (query, expected) in xtermReplies {
            let (terminal, replies) = try engineTerminal()
            terminal.writeString(query)
            XCTAssertEqual(replies(), expected, "reply to query")
            terminal.close()
        }
    }

    func testQueryDECXCPRGetsDECForm() throws {
        let (terminal, replies) = try engineTerminal()
        defer { terminal.close() }
        terminal.writeString("\u{1B}[?6n")
        XCTAssertEqual(replies(), ["\u{1B}[?1;1;1R"])
    }

    func testQueryPixelSizeAndColourAnsweredByLibghostty() throws {
        let (terminal, replies) = try engineTerminal()
        defer { terminal.close() }
        try terminal.setCellSize(width: 9, height: 18)
        try terminal.setDefaultColors(foreground: 0xFFFF_FFFF, background: 0xFF00_0000, cursor: 0xFF00_FF00)
        terminal.writeString("\u{1B}[16t\u{1B}]11;?\u{1B}\\")
        XCTAssertEqual(replies().count, 2)
        XCTAssertEqual(replies().first, "\u{1B}[6;18;9t")
        XCTAssertTrue(replies().last!.hasPrefix("\u{1B}]11;rgb:0000/0000/0000"), replies().last!)
    }

    func testQueryModelRepliesCPRWithCursorPosition() throws {
        let (terminal, replies) = try engineTerminal()
        defer { terminal.close() }
        terminal.writeString("hello\r\nworld\u{1B}[6n")
        XCTAssertEqual(replies(), ["\u{1B}[2;6R"])
    }

    func testQueryResizeTypedTextBracketedPasteFollowGhostty() throws {
        let (terminal, _) = try engineTerminal()
        defer { terminal.close() }
        try terminal.resize(cols: 30, rows: 6, cellWidth: 9, cellHeight: 18)
        XCTAssertEqual([terminal.cols, terminal.rows], [30, 6])
        var out: [String] = []
        out.append(String(decoding: try encodePaste("ls", bracketed: false), as: UTF8.self))
        out.append(String(decoding: try encodePaste("a\nb", bracketed: false), as: UTF8.self))
        terminal.writeString("\u{1B}[?2004h")
        // The Dart model's paste() strips ESC/control codepoints first
        // (ghostty_terminal_model.dart); encodePaste then only wraps.
        let sanitized = "x\u{1B}y".unicodeScalars.filter { $0.value >= 0x20 }.map(String.init).joined()
        out.append(String(decoding: try encodePaste(sanitized, bracketed: terminal.bracketedPaste), as: UTF8.self))
        XCTAssertEqual(out, ["ls", "a\rb", "\u{1B}[200~xy\u{1B}[201~"])
    }

    func testQueryOSC10_11_12AnsweredOnceFromDefaultColours() throws {
        let terminal = try Terminal(cols: 20, rows: 3)
        defer { terminal.close() }
        var replies: [String] = []
        terminal.setWritePty { replies.append(String(decoding: $0, as: UTF8.self)) }
        try terminal.setDefaultColors(foreground: 0xFFD8_DEE9, background: 0xFF1B_1F26, cursor: 0xFFFF_CC00)
        terminal.writeString("\u{1B}]10;?\u{1B}\\\u{1B}]11;?\u{7}\u{1B}]12;?\u{7}")
        XCTAssertEqual(replies, [
            "\u{1B}]10;rgb:d8d8/dede/e9e9\u{1B}\\",
            "\u{1B}]11;rgb:1b1b/1f1f/2626\u{7}",
            "\u{1B}]12;rgb:ffff/cccc/0000\u{7}",
        ])
    }

    func testQueryGoldenRepliesMatchDartExpectations() throws {
        // model_test XM-34: libghostty's own (default DA) replies for the
        // golden queries, with only the size report installed.
        let golden = try Fixtures.golden()
        let expected: [String: String] = [
            "da1": "\u{1B}[?62;22c", "da1_zero": "\u{1B}[?62;22c", "da2": "\u{1B}[>1;0;0c",
            "dsr_status": "\u{1B}[0n", "cpr": "\u{1B}[3;5R", "csi_18t": "\u{1B}[8;24;80t",
            "csi_14t": "\u{1B}[4;432;720t", "csi_16t": "\u{1B}[6;18;9t", "csi_19t": "\u{1B}[9;24;80t",
            "decrqm_2004": "\u{1B}[?2004;2$y", "osc_10_query": "", "osc_11_query": "",
            "xtversion": "\u{1B}P>|libghostty\u{1B}\\",
        ]
        var differences: [String] = []
        for (name, entry) in golden["replies"] as! [String: Any] {
            let replyEntry = entry as! [String: Any]
            let terminal = try Terminal(cols: 80, rows: 24, cellWidth: 9, cellHeight: 18)
            defer { terminal.close() }
            var out: [UInt8] = []
            terminal.setWritePty { out.append(contentsOf: $0) }
            terminal.setSizeReport()
            terminal.write(unhex(replyEntry["query"] as! String))
            let ghostty = String(decoding: out, as: UTF8.self)
            XCTAssertEqual(ghostty, expected[name], name)
            let xterm = (replyEntry["replies"] as! [String]).map { String(decoding: unhex($0), as: UTF8.self) }.joined()
            if xterm != ghostty { differences.append(name) }
        }
        XCTAssertEqual(differences.sorted(),
                       ["csi_14t", "csi_16t", "csi_19t", "da1", "da1_zero", "da2", "decrqm_2004", "xtversion"].sorted())
    }

    // MARK: resize 10000 lines 80 -> 44 -> 80

    func testResize10000Lines80to44to80KeepsRowsAndCursor() throws {
        let terminal = try Terminal(cols: 80, rows: 24, scrollbackBytes: 64 << 20, scrollbackLines: 20000)
        defer { terminal.close() }
        var chunk: [UInt8] = []
        for i in 0 ..< 10000 {
            chunk += Array("row \(i)\r\n".utf8)
        }
        terminal.write(chunk)
        let cursorBefore = (terminal.cursorX, terminal.cursorY)
        let totalBefore = terminal.totalRows
        XCTAssertEqual(try terminal.rowText(terminal.totalRows - 2), "row 9999")

        try terminal.resize(cols: 44, rows: 24)
        XCTAssertEqual(try terminal.rowText(0), "row 0")
        XCTAssertEqual(try terminal.rowText(terminal.totalRows - 2), "row 9999")

        try terminal.resize(cols: 80, rows: 24)
        XCTAssertEqual(terminal.totalRows, totalBefore)
        XCTAssertEqual(try terminal.rowText(0), "row 0")
        XCTAssertEqual(try terminal.rowText(terminal.totalRows - 2), "row 9999")
        XCTAssertEqual(try terminal.rowText(5000), "row 5000")
        // Same libghostty build as the Dart wrapper: cursor returns to the
        // same active-area cell after the round trip.
        XCTAssertEqual(terminal.cursorX, cursorBefore.0)
        XCTAssertEqual(terminal.cursorY, cursorBefore.1)
    }

    // MARK: constructor fault injection (≥3 places, leak counter zero)

    func testConstructorFaultInjectionLeavesNoLiveInstances() throws {
        let baseT = Terminal.liveInstanceCount
        let baseR = RenderState.liveInstanceCount
        struct Injected: Error {}
        // Three required stages plus the rest of the Dart stage list.
        for stage in ["render.state", "resize", "kitty"] {
            XCTAssertThrowsError(try Terminal(afterAllocation: { s in
                if s == stage { throw Injected() }
            })) { _ in }
            XCTAssertEqual(Terminal.liveInstanceCount, baseT, "terminal leak at \(stage)")
            XCTAssertEqual(RenderState.liveInstanceCount, baseR, "render leaked at \(stage)")
        }
        for stage in ["render.rows", "render.cells", "render.images", "options"] {
            XCTAssertThrowsError(try Terminal(afterAllocation: { s in
                if s == stage { throw Injected() }
            }))
            XCTAssertEqual(Terminal.liveInstanceCount, baseT, "terminal leak at \(stage)")
            XCTAssertEqual(RenderState.liveInstanceCount, baseR, "render leaked at \(stage)")
        }
        for stage in ["state", "rows", "cells", "images"] {
            XCTAssertThrowsError(try RenderState(afterNativeAllocation: { s in
                if s == stage { throw Injected() }
            }))
            XCTAssertEqual(RenderState.liveInstanceCount, baseR, "render leak at \(stage)")
        }
        // Success path balances too, including double close.
        let terminal = try Terminal()
        XCTAssertEqual(Terminal.liveInstanceCount, baseT + 1)
        terminal.close()
        terminal.close()
        XCTAssertEqual(Terminal.liveInstanceCount, baseT)
        XCTAssertEqual(RenderState.liveInstanceCount, baseR)
    }

    // MARK: callback must not re-enter write (queued until outer write returns)

    func testCallbackReentrantWriteIsQueuedNotAppliedInsideCallback() throws {
        let terminal = try Terminal(cols: 20, rows: 3)
        defer { terminal.close() }
        var insideRowText: String? = nil
        var callbackCount = 0
        terminal.setWritePty { _ in
            callbackCount += 1
            if callbackCount == 1 {
                // Attempting a write from inside a callback (a query reply
                // arrives synchronously from vt_write) must not re-enter the
                // parser: it is queued behind the outer write.
                terminal.writeString("QUEUED")
                insideRowText = try? terminal.rowText(0)
            }
        }
        terminal.writeString("\u{1B}[6n") // CPR query -> write-pty callback
        XCTAssertGreaterThan(callbackCount, 0)
        XCTAssertEqual(insideRowText, "", "queued bytes must not be visible inside the callback")
        XCTAssertEqual(try terminal.rowText(0), "QUEUED")
    }

    // MARK: callbacks — title, OSC 7, OSC 52, bell, OSC 133, notifications

    func testCallbacksTitlePwdClipboardBellSemanticNotification() throws {
        let terminal = try Terminal(cols: 30, rows: 10)
        defer { terminal.close() }
        var titles: [String] = []
        terminal.onTitleChanged = { titles.append($0) }
        var pwds: [String] = []
        terminal.onPwdChanged = { pwds.append($0) }
        var bells = 0
        terminal.onBell = { bells += 1 }
        var clip: [String] = []
        var clipReplies: [String] = []
        terminal.setWritePty { clipReplies.append(String(decoding: $0, as: UTF8.self)) }
        terminal.onClipboardWrite = { text in
            clip.append(text)
            return true
        }
        var steps: [SemanticPromptEvent] = []
        terminal.onSemanticPrompt = { steps.append($0) }
        var notes: [(String, String)] = []
        terminal.onDesktopNotification = { notes.append(($0, $1)) }

        terminal.writeString("\u{1B}]0;My Title\u{7}")
        XCTAssertEqual(titles, ["My Title"])
        XCTAssertEqual(terminal.title, "My Title")

        terminal.writeString("\u{1B}]7;file://host/Users/me/src%20x\u{7}")
        XCTAssertEqual(pwds, ["file://host/Users/me/src%20x"])
        XCTAssertEqual(terminal.pwd, "file://host/Users/me/src%20x")
        terminal.onPwdChanged = nil
        terminal.writeString("\u{1B}]7;file://host/tmp\u{7}")
        XCTAssertEqual(pwds.count, 1)
        XCTAssertEqual(terminal.pwd, "file://host/tmp")

        terminal.writeString("ding\u{7}")
        XCTAssertEqual(bells, 1)

        let clipB64 = Data("héllo 中".utf8).base64EncodedString()
        terminal.writeString("\u{1B}]52;c;\(clipB64)\u{7}\u{1B}]52;c;?\u{7}")
        XCTAssertEqual(clip, ["héllo 中"])
        XCTAssertEqual(clipReplies, ["\u{1B}]52;c;\u{7}"])

        terminal.writeString("\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}ls\r\n\u{1B}]133;C\u{7}out\r\n\u{1B}]133;D;2\u{7}")
        XCTAssertEqual(steps.map(\.step), [.promptStart, .inputStart, .outputStart, .commandEnd])
        XCTAssertEqual(steps.last?.exitCode, 2)
        XCTAssertNil(steps[2].exitCode)

        terminal.writeString("\u{1B}]9;tty=/dev/ttys004\u{7}\u{1B}]777;notify;Title;Body\u{7}")
        XCTAssertEqual(notes.map { "\($0.0)|\($0.1)" }, ["|tty=/dev/ttys004", "Title|Body"])
    }

    // MARK: selection (model_test XM-10..14, 21)

    func testSelectionWordLineOutputAndSetClear() throws {
        let golden = try Fixtures.golden()
        let separators = (golden["wordSeparators"] as! [Int]).map { UInt32($0) }
        func fixtureTerminal(_ name: String) throws -> Terminal {
            let fixture = (golden["text"] as! [String: Any])[name] as! [String: Any]
            let terminal = try Terminal(cols: fixture["cols"] as! Int, rows: fixture["rows"] as! Int)
            terminal.wordBoundaries = separators
            terminal.write(unhex(fixture["input"] as! String))
            return terminal
        }

        // Golden word probes: same comparisons as model_test.
        var compared = 0
        var differences: [String] = []
        for name in (golden["text"] as! [String: Any]).keys {
            let fixture = (golden["text"] as! [String: Any])[name] as! [String: Any]
            let terminal = try fixtureTerminal(name)
            defer { terminal.close() }
            for probe in fixture["words"] as! [[String: Any]] {
                let x = probe["x"] as! Int, y = probe["y"] as! Int
                let range = terminal.wordAt(col: x, row: y)
                let ghosttyText = range.map { try! terminal.text($0) }
                compared += 1
                if ghosttyText != probe["text"] as? String {
                    differences.append("\(name) (\(x),\(y)): xterm \(probe["text"] as? String ?? "nil") ghostty \(ghosttyText ?? "nil")")
                }
            }
        }
        XCTAssertGreaterThan(compared, 40)
        XCTAssertEqual(differences, [
            "wrapped (3,0): xterm abcdefghij ghostty abcdefghijklmnopqrstuvwxyz0123",
            "wrapped (9,0): xterm abcdefghij ghostty abcdefghijklmnopqrstuvwxyz0123",
            "wrapped (0,1): xterm klmnopqrst ghostty abcdefghijklmnopqrstuvwxyz0123",
        ])

        let wrapped = try fixtureTerminal("wrapped")
        defer { wrapped.close() }
        let line = try XCTUnwrap(wrapped.lineAt(col: 2, row: 1))
        XCTAssertEqual(try wrapped.text(line), "abcdefghijklmnopqrstuvwxyz0123")
        XCTAssertEqual(line.start, CellPos(col: 0, row: 0))
        XCTAssertEqual(try wrapped.text(try XCTUnwrap(wrapped.selectAllRange())), "abcdefghijklmnopqrstuvwxyz0123\nnext")

        let shell = try Terminal(cols: 30, rows: 10)
        defer { shell.close() }
        shell.writeString("\u{1B}]133;A\u{7}$ \u{1B}]133;B\u{7}ls\r\n\u{1B}]133;C\u{7}one\r\ntwo\r\n\u{1B}]133;D;0\u{7}\u{1B}]133;A\u{7}$ ")
        let output = shell.outputAt(col: 1, row: 2)
        XCTAssertNotNil(output)
        XCTAssertEqual(try shell.text(output!), "one\ntwo")
        XCTAssertNil(shell.outputAt(col: 0, row: 0))

        // Shell boundaries vs Ghostty's own.
        let own = try Terminal(cols: 40, rows: 3)
        defer { own.close() }
        own.writeString("foo=bar baz")
        XCTAssertEqual(try own.text(own.wordAt(col: 1, row: 0)!), "foo=bar")
        own.wordBoundaries = separators
        XCTAssertEqual(try own.text(own.wordAt(col: 1, row: 0)!), "foo")

        // Set / read back / survive scrolling / clear.
        let sel = try Terminal(cols: 20, rows: 4)
        defer { sel.close() }
        sel.writeString("alpha\r\nbeta\r\ngamma")
        XCTAssertNil(sel.selection)
        let range = SelectionRange(start: CellPos(col: 0, row: 1), end: CellPos(col: 3, row: 1))
        try sel.setSelection(range)
        XCTAssertEqual(sel.selection, range)
        XCTAssertEqual(try sel.selectedText(), "beta")
        sel.writeString("\r\nd\r\ne\r\nf\r\ng")
        XCTAssertGreaterThan(sel.scrollbackRows, 0)
        XCTAssertEqual(try sel.selectedText(), "beta")
        sel.clearSelection()
        XCTAssertNil(sel.selection)
        XCTAssertEqual(try sel.selectedText(), "")

        // Reversed ranges.
        let rev = try Terminal(cols: 20, rows: 4)
        defer { rev.close() }
        rev.writeString("alpha\r\nbeta")
        let reversed = SelectionRange(start: CellPos(col: 2, row: 1), end: CellPos(col: 1, row: 0))
        try rev.setSelection(reversed)
        XCTAssertEqual(rev.selection, reversed)
        XCTAssertEqual(rev.ordered(reversed), SelectionRange(start: CellPos(col: 1, row: 0), end: CellPos(col: 2, row: 1)))
        XCTAssertEqual(try rev.selectedText(), "lpha\nbet")
        XCTAssertTrue(rev.rangeContains(reversed, col: 4, row: 0))
        XCTAssertFalse(rev.rangeContains(reversed, col: 3, row: 1))

        XCTAssertThrowsError(try rev.setSelection(SelectionRange(start: CellPos(col: 0, row: 0), end: CellPos(col: 0, row: 9))))
    }

    // MARK: modes, cells, cursor (model_test XM-27/31, model_2c)

    func testModesCellsCursorAndTrackedPositions() throws {
        let terminal = try Terminal(cols: 20, rows: 3)
        defer { terminal.close() }
        terminal.writeString("\u{1B}[1;3;4mB\u{1B}[0m\u{1B}[2;7;9mz\u{1B}[0m中e\u{301}\u{1B}]8;;https://x.test\u{7}L\u{1B}]8;;\u{7}")
        let bold = try XCTUnwrap(terminal.cellAt(col: 0, row: 0))
        XCTAssertEqual(bold.text, "B")
        XCTAssertEqual(bold.width, 1)
        XCTAssertTrue(bold.bold && bold.italic)
        XCTAssertEqual(bold.underline, 1)
        let faint = try XCTUnwrap(terminal.cellAt(col: 1, row: 0))
        XCTAssertTrue(faint.faint && faint.inverse && faint.strikethrough && !faint.bold)
        XCTAssertEqual(terminal.cellAt(col: 2, row: 0)?.text, "中")
        XCTAssertEqual(terminal.cellAt(col: 2, row: 0)?.width, 2)
        XCTAssertEqual(terminal.cellAt(col: 3, row: 0)?.width, 0)
        XCTAssertFalse(terminal.cellAt(col: 3, row: 0)!.hasText)
        XCTAssertEqual(terminal.cellAt(col: 4, row: 0)?.codepoints, [0x65, 0x301])
        XCTAssertEqual(terminal.cellAt(col: 5, row: 0)?.hyperlink, "https://x.test")
        XCTAssertNil(terminal.cellAt(col: 4, row: 0)?.hyperlink)
        XCTAssertNil(terminal.cellAt(col: 0, row: 9))

        // Colours coded like Dart model_2c.
        let coloured = try Terminal(cols: 10, rows: 2)
        defer { coloured.close() }
        coloured.writeString("a\u{1B}[31;42mb\u{1B}[38;2;1;2;3;48;5;200mc\u{1B}[0m")
        let a = coloured.cellAt(col: 0, row: 0)!, b = coloured.cellAt(col: 1, row: 0)!, c = coloured.cellAt(col: 2, row: 0)!
        XCTAssertEqual(a.foreground, 0)
        XCTAssertEqual(a.background, 0)
        XCTAssertNotEqual(b.foreground, 0)
        XCTAssertNotEqual(b.background, 0)
        XCTAssertNotEqual(b.foreground, b.background)
        XCTAssertNotEqual(c.foreground, b.foreground)
        // An erased cell keeps the background colour it was erased with.
        coloured.writeString("\u{1B}[44m\u{1B}[K\u{1B}[0m")
        XCTAssertFalse(coloured.cellAt(col: 3, row: 0)!.hasText)
        XCTAssertNotEqual(coloured.cellAt(col: 3, row: 0)!.background, 0)
        XCTAssertNotEqual(c.background, b.background)

        // Cursor / modes.
        let cursorTerm = try Terminal(cols: 10, rows: 4)
        defer { cursorTerm.close() }
        cursorTerm.writeString("a\r\nb\r\nc\r\nd\r\ne\u{1B}[?25l")
        XCTAssertEqual([cursorTerm.cursorX, cursorTerm.cursorY, cursorTerm.scrollbackRows, cursorTerm.cursorScreenRow], [1, 3, 1, 4])
        XCTAssertFalse(cursorTerm.cursorVisibleMode)
        cursorTerm.writeString("\u{1B}[?25h\r0123456789")
        XCTAssertTrue(cursorTerm.cursorVisibleMode)
        XCTAssertTrue(cursorTerm.cursorPendingWrap)
        cursorTerm.writeString("\u{1B}[5 q")
        _ = try cursorTerm.renderState.update(cursorTerm)
        XCTAssertEqual(cursorTerm.renderState.cursorStyle, .bar)
        XCTAssertTrue(cursorTerm.renderState.cursorBlinking)
        cursorTerm.writeString("\u{1B}[4 q")
        _ = try cursorTerm.renderState.update(cursorTerm)
        XCTAssertEqual(cursorTerm.renderState.cursorStyle, .underline)
        XCTAssertFalse(cursorTerm.renderState.cursorBlinking)

        XCTAssertFalse(cursorTerm.isAltScreen)
        cursorTerm.writeString("\u{1B}[?1049h")
        XCTAssertTrue(cursorTerm.isAltScreen)
        cursorTerm.writeString("\u{1B}[?1049l")
        XCTAssertFalse(cursorTerm.isAltScreen)

        let mouse = try Terminal(cols: 10, rows: 3)
        defer { mouse.close() }
        XCTAssertEqual(mouse.mouseTracking, MouseTracking.none)
        XCTAssertEqual(mouse.mouseFormat, MouseFormat.x10)
        for (seq, tracking) in [("\u{1B}[?9h", MouseTracking.x10), ("\u{1B}[?1000h", .normal),
                                ("\u{1B}[?1002h", .button), ("\u{1B}[?1003h", .any)] as [(String, MouseTracking)] {
            mouse.writeString(seq)
            XCTAssertEqual(mouse.mouseTracking, tracking, seq.debugDescription)
        }
        for (seq, format) in [("\u{1B}[?1005h", MouseFormat.utf8), ("\u{1B}[?1015h", .urxvt),
                              ("\u{1B}[?1006h", .sgr), ("\u{1B}[?1016h", .sgrPixels)] as [(String, MouseFormat)] {
            mouse.writeString(seq)
            XCTAssertEqual(mouse.mouseFormat, format, seq.debugDescription)
        }
        mouse.writeString("\u{1B}[?1003l\u{1B}[?1002l\u{1B}[?1000l\u{1B}[?9l")
        XCTAssertEqual(mouse.mouseTracking, .none)

        XCTAssertFalse(mouse.bracketedPaste)
        mouse.writeString("\u{1B}[?2004h\u{1B}[?1h\u{1B}=")
        XCTAssertTrue(mouse.bracketedPaste)
        XCTAssertTrue(mouse.mode(DecMode.cursorKeys))
        XCTAssertTrue(mouse.mode(DecMode.keypadKeys))
        try mouse.setMode(DecMode.bracketedPaste, false)
        XCTAssertFalse(mouse.bracketedPaste)
        XCTAssertFalse(mouse.mode(20, ansi: true))
        mouse.writeString("\u{1B}[20h")
        XCTAssertTrue(mouse.mode(20, ansi: true))

        // Tracked positions.
        let tracked = try Terminal(cols: 10, rows: 2)
        defer { tracked.close() }
        tracked.writeString("a\r\nb")
        let mark = try tracked.track(col: 1, row: 1)
        defer { mark.close() }
        XCTAssertEqual(mark.position, CellPos(col: 1, row: 1))
        tracked.writeString("\r\nc\r\nd")
        XCTAssertEqual(mark.position, CellPos(col: 1, row: 1))
        tracked.writeString("\u{1B}[3J\u{1B}[2J")
        XCTAssertNil(mark.position)
        XCTAssertThrowsError(try tracked.track(col: 0, row: 99))
        let altTerm = try Terminal(cols: 10, rows: 3)
        defer { altTerm.close() }
        altTerm.writeString("main")
        let mainMark = try altTerm.track(col: 0, row: 0)
        defer { mainMark.close() }
        XCTAssertFalse(mainMark.alternate)
        altTerm.writeString("\u{1B}[?1049h")
        let altMark = try altTerm.track(col: 0, row: 0)
        defer { altMark.close() }
        XCTAssertTrue(altMark.alternate)
        XCTAssertEqual(mainMark.position, CellPos(col: 0, row: 0))
    }

    func testDeviceAttributesReportAndRestoreDefault() throws {
        let terminal = try Terminal(cols: 10, rows: 2)
        defer { terminal.close() }
        var replies: [String] = []
        terminal.setWritePty { replies.append(String(decoding: $0, as: UTF8.self)) }
        try terminal.setDeviceAttributes(conformanceLevel: 1, features: [2])
        terminal.writeString("\u{1B}[c\u{1B}[>c\u{1B}[=c")
        XCTAssertEqual(replies, ["\u{1B}[?1;2c", "\u{1B}[>0;0;0c", "\u{1B}P!|00000000\u{1B}\\"])
        try terminal.setDeviceAttributes()
        replies = []
        terminal.writeString("\u{1B}[c")
        XCTAssertEqual(replies, ["\u{1B}[?62;22c"])
    }

    func testScrollbackLimitAndViewportFollow() throws {
        let terminal = try Terminal(cols: 80, rows: 24, scrollbackBytes: 16 << 20, scrollbackLines: 6000)
        defer { terminal.close() }
        XCTAssertEqual(terminal.scrollbackLineLimit, 6000)
        var chunk: [UInt8] = []
        for i in 0 ..< 20000 {
            chunk += Array("row \(i)\r\n".utf8)
            if chunk.count > 1 << 16 {
                terminal.write(chunk)
                chunk = []
            }
        }
        terminal.write(chunk)
        XCTAssertTrue((5000 ... 6000).contains(terminal.scrollbackRows), "\(terminal.scrollbackRows)")
        XCTAssertEqual(try terminal.rowText(terminal.totalRows - 2), "row 19999")
        terminal.scrollbackLineLimit = nil
        XCTAssertNil(terminal.scrollbackLineLimit)

        let view = try Terminal(cols: 10, rows: 5)
        defer { view.close() }
        for i in 0 ..< 20 {
            view.writeString("line \(i)\r\n")
        }
        XCTAssertEqual(view.totalRows, 21)
        XCTAssertEqual(view.scrollbackRows, 16)
        XCTAssertTrue(view.viewportAtBottom)
        XCTAssertEqual(view.scrollbar().total, 21)
        XCTAssertEqual(view.scrollbar().offset, 16)
        XCTAssertEqual(view.scrollbar().length, 5)
        view.scrollToRow(3)
        XCTAssertEqual(view.scrollbar().offset, 3)
        XCTAssertFalse(view.viewportAtBottom)
        view.scrollDelta(-2)
        XCTAssertEqual(view.scrollbar().offset, 1)
        view.scrollToBottom()
        XCTAssertTrue(view.viewportAtBottom)
        XCTAssertEqual(try view.rowText(3), "line 3")
    }

    // MARK: dirty row iteration

    func testDirtyRowIterationAndClean() throws {
        let terminal = try Terminal(cols: 20, rows: 4)
        defer { terminal.close() }
        let state = terminal.renderState
        terminal.writeString("hello")
        let dirty = try state.update(terminal)
        XCTAssertNotEqual(dirty, 0)
        let dirtyRows = state.readDirtyRows()
        XCTAssertFalse(dirtyRows.isEmpty)
        XCTAssertTrue(dirtyRows.contains { $0.viewportRow == 0 && $0.cells.first?.graphemes == "h" })
        state.clean()
        _ = try state.update(terminal)
        XCTAssertEqual(state.lastDirty, 0)
        XCTAssertTrue(state.readDirtyRows().isEmpty)
        terminal.writeString("!")
        _ = try state.update(terminal)
        XCTAssertFalse(state.readDirtyRows().isEmpty)
    }

    // MARK: Kitty PNG (terminal_test.dart)

    func testKittyPngPlacedImageWithPixels() throws {
        installPngDecoder()
        let terminal = try Terminal(cols: 40, rows: 10, cellWidth: 10, cellHeight: 20,
                                     kittyImageStorageBytes: 8 << 20)
        defer { terminal.close() }
        var replies: [UInt8] = []
        terminal.setWritePty { replies.append(contentsOf: $0) }
        let png = makePng(width: 40, height: 20) { x, y in 0xFF00_0000 | UInt32(x * 6 << 8) | UInt32(y * 12) }
        terminal.writeString("\u{1B}[3;5H")
        terminal.writeString(kittyPngApc(png, imageId: 7))
        XCTAssertTrue(replies.isEmpty, "q=2 asks the terminal not to reply")
        let state = terminal.renderState
        _ = try state.update(terminal)
        let images = state.readImages()
        XCTAssertEqual(images.count, 1)
        XCTAssertEqual(images.first?.imageId, 7)
        XCTAssertEqual(images.first?.col, 4)
        XCTAssertEqual(images.first?.row, 2)
        XCTAssertEqual(images.first?.columns, 4)
        XCTAssertEqual(images.first?.rows, 1)
        XCTAssertEqual(images.first?.pixelWidth, 40)
        XCTAssertEqual(images.first?.pixelHeight, 20)

        let pixels = try XCTUnwrap(terminal.kittyImage(7))
        XCTAssertEqual(pixels.width, 40)
        XCTAssertEqual(pixels.height, 20)
        XCTAssertEqual(Array(pixels.rgba.prefix(4)), [0, 0, 0, 255])
        let last = (19 * 40 + 39) * 4
        XCTAssertEqual(Array(pixels.rgba[last ..< last + 4]), [0, UInt8((39 * 6) & 0xFF), UInt8((19 * 12) & 0xFF), 255])
    }

    func testKittyPngOverLimitIsRefused() throws {
        var decoded = 0
        installPngDecoder { _ in
            decoded += 1
            return nil
        }
        defer { installPngDecoder() }
        let terminal = try Terminal(cols: 80, rows: 20, kittyImageStorageBytes: 8 << 20)
        defer { terminal.close() }
        var replies: [String] = []
        terminal.setWritePty { replies.append(String(decoding: $0, as: UTF8.self)) }
        var oversized = [UInt8](repeating: 0, count: Terminal.maxDecodedPngBytes + 1)
        oversized[0] = 0x89
        oversized[1] = 0x50
        let b64 = Data(oversized).base64EncodedString()
        terminal.writeString("\u{1B}_Ga=T,f=100,i=7,m=0;\(b64)\u{1B}\\")
        XCTAssertEqual(decoded, 0)
        XCTAssertFalse(replies.isEmpty)
        XCTAssertFalse(replies.joined().contains("OK"))
        replies = []
        terminal.writeString("\u{1B}_Ga=T,f=100,q=2,i=8,m=0;\(b64)\u{1B}\\")
        XCTAssertEqual(decoded, 0)
        XCTAssertTrue(replies.isEmpty)
        _ = try terminal.renderState.update(terminal)
        XCTAssertTrue(terminal.renderState.readImages().isEmpty)
    }

    func testKittyIcatFixturePlacesImage() throws {
        installPngDecoder()
        let terminal = try Terminal(cols: 100, rows: 40, kittyImageStorageBytes: 8 << 20, scrollbackLines: 1000)
        defer { terminal.close() }
        terminal.write([UInt8](try Fixtures.data("kitty_icat.bin")))
        _ = try terminal.renderState.update(terminal)
        let images = terminal.renderState.readImages()
        XCTAssertEqual(images.count, 1, "the fixture must hold a picture")
        XCTAssertEqual(images.first?.pixelWidth, 320)
        XCTAssertEqual(images.first?.pixelHeight, 200)
        XCTAssertEqual(images.first?.imageId, 31)
        XCTAssertNotNil(terminal.kittyImage(31))
    }
}
