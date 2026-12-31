import GhosttyVT
import XCTest

/// SP-01 smoke test: the SwiftPM binary target links, a terminal can be
/// created from Swift, VT bytes written to it land on the grid, and the
/// first row reads back through the render state. One case, on purpose:
/// SP-02 replaces this with the full TerminalCore wrapper and its fixtures.
final class GhosttyVTTests: XCTestCase {
    func testNewWriteHiReadsBackFirstRow() throws {
        var terminalBox: GhosttyTerminal?
        XCTAssertEqual(ghostty_terminal_new(nil, &terminalBox, 80, 24), GHOSTTY_SUCCESS)
        let terminal = try XCTUnwrap(terminalBox)
        defer { ghostty_terminal_free(terminal) }

        let bytes: [UInt8] = Array("hi".utf8)
        bytes.withUnsafeBufferPointer { buffer in
            ghostty_terminal_vt_write(terminal, buffer.baseAddress, buffer.count)
        }

        var stateBox: GhosttyRenderState?
        XCTAssertEqual(ghostty_render_state_new(nil, &stateBox), GHOSTTY_SUCCESS)
        let state = try XCTUnwrap(stateBox)
        defer { ghostty_render_state_free(state) }
        XCTAssertEqual(ghostty_render_state_update(state, terminal), GHOSTTY_SUCCESS)

        var iteratorBox: GhosttyRenderStateRowIterator?
        XCTAssertEqual(
            ghostty_render_state_row_iterator_new(nil, &iteratorBox), GHOSTTY_SUCCESS)
        let iterator = try XCTUnwrap(iteratorBox)
        defer { ghostty_render_state_row_iterator_free(iterator) }
        var iteratorOut = iterator
        XCTAssertEqual(
            ghostty_render_state_get(
                state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iteratorOut),
            GHOSTTY_SUCCESS)

        var cellsBox: GhosttyRenderStateRowCells?
        XCTAssertEqual(
            ghostty_render_state_row_cells_new(nil, &cellsBox), GHOSTTY_SUCCESS)
        let cells = try XCTUnwrap(cellsBox)
        defer { ghostty_render_state_row_cells_free(cells) }

        XCTAssertTrue(ghostty_render_state_row_iterator_next(iterator))
        var cellsOut = cells
        XCTAssertEqual(
            ghostty_render_state_row_get(
                iterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cellsOut),
            GHOSTTY_SUCCESS)

        var text = ""
        var storage = [UInt8](repeating: 0, count: 64)
        while ghostty_render_state_row_cells_next(cells) {
            var cellLen = 0
            let capacity = storage.count
            storage.withUnsafeMutableBytes { raw in
                var buffer = GhosttyBuffer()
                buffer.ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self)
                buffer.cap = capacity
                XCTAssertEqual(
                    ghostty_render_state_row_cells_get(
                        cells,
                        GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8,
                        &buffer),
                    GHOSTTY_SUCCESS)
                cellLen = buffer.len
            }
            if cellLen > 0 {
                text += String(decoding: storage.prefix(cellLen), as: UTF8.self)
            }
        }
        XCTAssertEqual(text, "hi")
    }
}
