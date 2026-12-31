import XCTest
@testable import TerminalCore

/// RD-1 (#610, audit NI-P0-6): styled cells resolve 256-colour indices
/// through the render state's palette; the palette offset must be the
/// struct's real field offset, not size - 768.
final class PaletteColorTests: XCTestCase {
    private let indices = [0, 1, 16, 254, 255]

    private func expected(_ index: Int) -> UInt32 {
        // Distinct per index: r = index, g = 255 - index, b = 0x5A.
        0xFF00_0000 | (UInt32(index) << 16) | (UInt32(255 - index) << 8) | 0x5A
    }

    func testStyledPaletteColoursMatchOSC4() throws {
        let terminal = try Terminal(cols: 20, rows: 4)
        defer { terminal.close() }
        var setup = ""
        for index in indices {
            setup += String(format: "\u{1B}]4;%d;rgb:%02x/%02x/5a\u{1B}\\", index, index, 255 - index)
        }
        terminal.writeString(setup)
        // Bold forces the style path (styleColor -> paletteColor).
        for index in indices {
            terminal.writeString("\u{1B}[1;38;5;\(index);48;5;\(index)mX\u{1B}[0m")
        }
        let state = terminal.renderState
        _ = try state.update(terminal)
        for rows in [state.readRows(), state.readRowsBulk()] {
            for (col, index) in indices.enumerated() {
                let cell = rows[0][col]
                XCTAssertEqual(cell.graphemes, "X")
                XCTAssertEqual(String(cell.foreground, radix: 16), String(expected(index), radix: 16),
                               "fg palette[\(index)]")
                XCTAssertEqual(String(cell.background, radix: 16), String(expected(index), radix: 16),
                               "bg palette[\(index)]")
            }
        }
    }
}

extension PaletteColorTests {
    func testPaletteOffsetIsTheFieldOffset() {
        XCTAssertEqual(RenderState.paletteOffset, 18)
    }
}
