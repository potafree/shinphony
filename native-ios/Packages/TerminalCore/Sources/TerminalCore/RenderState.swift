import Foundation
import GhosttyVT

/// Reads one frame out of a `Terminal` into reusable Swift structures.
/// Mirrors Dart `GhosttyRenderState`: the render state is a stable copy of
/// the grid, so it can be read while the terminal keeps parsing.
public final class RenderState {
    /// Live wrapper count, for constructor fault-injection leak tests.
    static var liveInstanceCount = 0

    private var state: GhosttyRenderState?
    private var rowIterator: GhosttyRenderStateRowIterator?
    private var rowCells: GhosttyRenderStateRowCells?
    private var imageIterator: GhosttyRenderStateImageIterator?
    private var closed = false
    private var counted = false

    private var colors = GhosttyRenderStateColors()

    public private(set) var defaultForeground: UInt32 = 0xFFD8_DEE9
    public private(set) var defaultBackground: UInt32 = 0xFF1B_1F26
    public private(set) var lastDirty: Int32 = 0
    public private(set) var imagesGeneration: UInt64 = 0
    public private(set) var cursorX: Int = -1
    public private(set) var cursorY: Int = -1
    public private(set) var cursorVisible = false
    public private(set) var cursorBlinking = false
    public private(set) var cursorStyle: CursorStyle = .block

    /// For each row the last read returned, its position relative to the
    /// viewport top (0... for viewport rows, negative above, >= rows below).
    public private(set) var viewportRows: [Int] = []

    private var rows: [[CellData]] = []
    private var graphemeStorage = [UInt8](repeating: 0, count: 256)

    /// - Parameter afterNativeAllocation: fault-injection hook called with
    ///   "state"/"rows"/"cells"/"images" after each native allocation;
    ///   throwing unwinds with no leak (ghostty_safety_test).
    public init(afterNativeAllocation: ((String) throws -> Void)? = nil) throws {
        var stateOut: GhosttyRenderState?
        var rowsOut: GhosttyRenderStateRowIterator?
        var cellsOut: GhosttyRenderStateRowCells?
        var imagesOut: GhosttyRenderStateImageIterator?
        do {
            try TerminalCoreError.check(
                ghostty_render_state_new(nil, &stateOut), "ghostty_render_state_new")
            try afterNativeAllocation?("state")
            try TerminalCoreError.check(
                ghostty_render_state_row_iterator_new(nil, &rowsOut), "ghostty_render_state_row_iterator_new")
            try afterNativeAllocation?("rows")
            try TerminalCoreError.check(
                ghostty_render_state_row_cells_new(nil, &cellsOut), "ghostty_render_state_row_cells_new")
            try afterNativeAllocation?("cells")
            try TerminalCoreError.check(
                ghostty_render_state_image_iterator_new(nil, &imagesOut),
                "ghostty_render_state_image_iterator_new")
            try afterNativeAllocation?("images")
        } catch {
            if let imagesOut { ghostty_render_state_image_iterator_free(imagesOut) }
            if let cellsOut { ghostty_render_state_row_cells_free(cellsOut) }
            if let rowsOut { ghostty_render_state_row_iterator_free(rowsOut) }
            if let stateOut { ghostty_render_state_free(stateOut) }
            throw error
        }
        state = stateOut
        rowIterator = rowsOut
        rowCells = cellsOut
        imageIterator = imagesOut
        RenderState.liveInstanceCount += 1
        counted = true
    }

    /// Captures the terminal now. Returns the raw dirty value
    /// (0 = not dirty, 1 = partial, 2 = full).
    @discardableResult
    public func update(_ terminal: Terminal) throws -> Int32 {
        guard let state, let handle = terminal.handle else {
            throw TerminalCoreError.invalidRange("render state or terminal is closed")
        }
        try TerminalCoreError.check(ghostty_render_state_update(state, handle), "ghostty_render_state_update")
        ghostty_sized_init(&colors, MemoryLayout<GhosttyRenderStateColors>.size)
        if ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_COLORS, &colors) == GHOSTTY_SUCCESS {
            defaultForeground = packRGB(colors.foreground)
            defaultBackground = packRGB(colors.background)
        }
        var cursor = GhosttyRenderStateCursor()
        ghostty_sized_init(&cursor, MemoryLayout<GhosttyRenderStateCursor>.size)
        if ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_CURSOR, &cursor) == GHOSTTY_SUCCESS {
            cursorVisible = cursor.visible && cursor.viewport_has_value
            cursorX = cursor.viewport_has_value ? Int(cursor.viewport_x) : -1
            cursorY = cursor.viewport_has_value ? Int(cursor.viewport_y) : -1
            cursorBlinking = cursor.blinking
            cursorStyle = CursorStyle(cursor.visual_style)
        }
        var dirty: Int32 = 0
        if ghostty_render_state_get(state, GHOSTTY_RENDER_STATE_DATA_DIRTY, &dirty) == GHOSTTY_SUCCESS {
            lastDirty = dirty
        }
        return lastDirty
    }

    /// Clears the dirty flags after a complete frame.
    public func clean() {
        guard let state else { return }
        ghostty_render_state_clean(state)
    }

    /// Asks the next update to capture rows above/below the viewport too.
    public func setOverscan(above: Int, below: Int) throws {
        guard let state else { throw TerminalCoreError.invalidRange("render state is closed") }
        var overscan = GhosttyRenderStateOverscan()
        overscan.above = UInt16(clamping: above)
        overscan.below = UInt16(clamping: below)
        try TerminalCoreError.check(
            ghostty_render_state_set(state, GHOSTTY_RENDER_STATE_OPT_OVERSCAN, &overscan),
            "ghostty_render_state_set(OVERSCAN)")
    }

    // MARK: - Row reading

    private func fetchRowIterator() -> Bool {
        guard let state, rowIterator != nil else { return false }
        var iterator = rowIterator
        return ghostty_render_state_get(
            state, GHOSTTY_RENDER_STATE_DATA_ROW_ITERATOR, &iterator) == GHOSTTY_SUCCESS
    }

    private func recordViewportRow(_ rowIndex: Int) {
        var viewportY: Int32 = 0
        if let rowIterator,
           ghostty_render_state_row_get(
               rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_VIEWPORT_Y, &viewportY) == GHOSTTY_SUCCESS {
            if viewportRows.count <= rowIndex {
                viewportRows.append(Int(viewportY))
            } else {
                viewportRows[rowIndex] = Int(viewportY)
            }
        } else if viewportRows.count <= rowIndex {
            viewportRows.append(rowIndex)
        }
    }

    private func trimViewportRows(to length: Int) {
        while viewportRows.count > length { viewportRows.removeLast() }
    }

    /// Reads every row of the current frame (per-cell path).
    public func readRows() -> [[CellData]] {
        guard fetchRowIterator(), let rowIterator else { return rows }
        var rowIndex = 0
        while ghostty_render_state_row_iterator_next(rowIterator) {
            if rows.count <= rowIndex { rows.append([]) }
            recordViewportRow(rowIndex)
            let row = readRowPerCell()
            rows[rowIndex] = row
            rowIndex += 1
        }
        while rows.count > rowIndex { rows.removeLast() }
        trimViewportRows(to: rowIndex)
        return rows
    }

    /// Reads every row with one bulk call per row (CELLS_RAW), falling back
    /// to the per-cell path for rows that carry styling, grapheme clusters,
    /// a soft-wrap spacer, or a palette-background content cell (the last
    /// only because the bulk path would need the palette table; results are
    /// identical either way).
    public func readRowsBulk() -> [[CellData]] {
        let layout = CellLayout.shared
        guard fetchRowIterator(), let rowIterator else { return rows }
        var rowIndex = 0
        while ghostty_render_state_row_iterator_next(rowIterator) {
            if rows.count <= rowIndex { rows.append([]) }
            recordViewportRow(rowIndex)
            if let values = rawRow(), !needsPerCell(values, layout) {
                rows[rowIndex] = readRowBulk(values, layout)
            } else {
                rows[rowIndex] = readRowPerCell()
            }
            rowIndex += 1
        }
        while rows.count > rowIndex { rows.removeLast() }
        trimViewportRows(to: rowIndex)
        return rows
    }

    /// Only the dirty rows since the last `clean()`, in viewport order,
    /// via `ghostty_render_state_row_iterator_next_dirty`.
    public func readDirtyRows() -> [DirtyRow] {
        guard fetchRowIterator(), let rowIterator else { return [] }
        var out: [DirtyRow] = []
        var fallbackIndex = 0
        var dirtyY: UInt16 = 0
        while ghostty_render_state_row_iterator_next_dirty(rowIterator, &dirtyY) {
            var viewportY: Int32 = 0
            let hasY = ghostty_render_state_row_get(
                rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_VIEWPORT_Y, &viewportY) == GHOSTTY_SUCCESS
            out.append(DirtyRow(viewportRow: hasY ? Int(viewportY) : fallbackIndex,
                                cells: readRowPerCell()))
            fallbackIndex += 1
        }
        return out
    }

    private func rawRow() -> [UInt64]? {
        guard let rowIterator else { return nil }
        var view = GhosttyCellsView()
        guard ghostty_render_state_row_get(
            rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS_RAW, &view) == GHOSTTY_SUCCESS,
              let ptr = view.ptr, view.len > 0 else { return nil }
        return Array(UnsafeBufferPointer(start: ptr, count: view.len))
    }

    private func needsPerCell(_ values: [UInt64], _ layout: CellLayout) -> Bool {
        for value in values {
            if layout.styleId(value) != 0 { return true }
            let tag = layout.tag(value)
            if tag == layout.graphemeTag || tag == layout.paletteTag { return true }
            if tag == layout.codepointTag && layout.wideValue(value) == layout.spacerHead { return true }
        }
        return false
    }

    private func readRowBulk(_ values: [UInt64], _ layout: CellLayout) -> [CellData] {
        var row: [CellData] = []
        row.reserveCapacity(values.count)
        for value in values {
            var cell = CellData()
            cell.foreground = defaultForeground
            cell.background = defaultBackground
            let tag = layout.tag(value)
            var text = ""
            if tag == layout.rgbTag {
                cell.background = 0xFF00_0000
                    | (UInt32(layout.red(value)) << 16)
                    | (UInt32(layout.green(value)) << 8)
                    | UInt32(layout.blue(value))
            } else {
                let codepoint = layout.codepoint(value)
                if codepoint != 0, let scalar = UnicodeScalar(UInt32(codepoint)) {
                    text = String(scalar)
                }
            }
            let wide = layout.wideValue(value)
            cell.graphemes = text
            cell.cellWidth = wide == layout.wide ? 2 : (wide == layout.spacerTail ? 0 : 1)
            row.append(cell)
        }
        return row
    }

    private func readRowPerCell() -> [CellData] {
        guard let rowIterator, let rowCells else { return [] }
        var cellsOut = rowCells
        guard ghostty_render_state_row_get(
            rowIterator, GHOSTTY_RENDER_STATE_ROW_DATA_CELLS, &cellsOut) == GHOSTTY_SUCCESS else { return [] }
        var row: [CellData] = []
        while ghostty_render_state_row_cells_next(rowCells) {
            row.append(readCell())
        }
        return row
    }

    /// Byte offset of `palette[256]` in GhosttyRenderStateColors (18 on
    /// render.h of the pinned library). Not `size - 768`: the struct has
    /// trailing padding, so that read palette[i + 2] (RD-1, NI-P0-6).
    static let paletteOffset = MemoryLayout<GhosttyRenderStateColors>.offset(of: \.palette)!

    private func paletteColor(_ index: Int) -> UInt32? {
        guard index >= 0, index < 256 else { return nil }
        return withUnsafePointer(to: colors) { base in
            let ptr = UnsafeRawPointer(base).advanced(by: RenderState.paletteOffset).assumingMemoryBound(to: GhosttyColorRgb.self)
            return packRGB(ptr[index])
        }
    }

    private func styleColor(_ color: GhosttyStyleColor) -> UInt32? {
        switch color.tag {
        case 0:
            return nil
        case 1:
            return paletteColor(Int(color.value.palette))
        default:
            return packRGB(color.value.rgb)
        }
    }

    private func readCell() -> [CellData].Element {
        var cell = CellData()
        guard let rowCells else { return cell }
        let graphemeCapacity = graphemeStorage.count
        graphemeStorage.withUnsafeMutableBytes { raw in
            var buffer = GhosttyBuffer()
            buffer.ptr = raw.baseAddress?.assumingMemoryBound(to: UInt8.self)
            buffer.cap = graphemeCapacity
            buffer.len = 0
            if ghostty_render_state_row_cells_get(
                rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_GRAPHEMES_UTF8, &buffer) == GHOSTTY_SUCCESS,
               buffer.len > 0, let base = raw.baseAddress {
                let bytes = UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: buffer.len)
                cell.graphemes = String(decoding: bytes, as: UTF8.self)
            }
        }
        cell.cellWidth = 1
        var rawCell: UInt64 = 0
        if ghostty_render_state_row_cells_get(
            rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_RAW, &rawCell) == GHOSTTY_SUCCESS {
            // GHOSTTY_CELL_DATA_WIDE writes the GhosttyCellWide enum
            // (narrow 0, wide 1, spacer tail 2); Dart reads it as a Bool,
            // so both cells of a wide character report width 2 here too.
            var wideValue: Int32 = 0
            if ghostty_cell_get(rawCell, GHOSTTY_CELL_DATA_WIDE, &wideValue) == GHOSTTY_SUCCESS {
                cell.cellWidth = wideValue != 0 ? 2 : 1
            }
        }
        var fg = GhosttyColorRgb()
        cell.foreground = ghostty_render_state_row_cells_get(
            rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_FG_COLOR, &fg) == GHOSTTY_SUCCESS
            ? packRGB(fg) : defaultForeground
        var bg = GhosttyColorRgb()
        cell.background = ghostty_render_state_row_cells_get(
            rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_BG_COLOR, &bg) == GHOSTTY_SUCCESS
            ? packRGB(bg) : defaultBackground
        var style = GhosttyStyle()
        if ghostty_render_state_row_cells_get(
            rowCells, GHOSTTY_RENDER_STATE_ROW_CELLS_DATA_STYLE, &style) == GHOSTTY_SUCCESS {
            let flags = style.flags
            cell.bold = flags & 0x01 != 0
            cell.italic = flags & 0x02 != 0
            cell.faint = flags & 0x04 != 0
            cell.strike = flags & 0x40 != 0
            cell.reverse = flags & 0x10 != 0
            cell.invisible = flags & 0x20 != 0
            cell.underline = (flags >> 8) != 0 && (flags >> 8) != 0xFF
            if flags != 0 {
                if let styled = styleColor(style.fg_color) { cell.foreground = styled }
                if let styled = styleColor(style.bg_color) { cell.background = styled }
            }
        }
        return cell
    }

    // MARK: - Images

    /// The Kitty images the renderer should draw this frame.
    public func readImages() -> [PlacedImage] {
        guard let state, let imageIterator else { return [] }
        var iteratorOut = imageIterator
        guard ghostty_render_state_get(
            state, GHOSTTY_RENDER_STATE_DATA_IMAGE_ITERATOR, &iteratorOut) == GHOSTTY_SUCCESS else { return [] }


        let keys: [GhosttyRenderStateImageData] = [
            GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_ID,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_KITTY_PLACEMENT_ID,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_LAYER,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_Z,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_COL,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_VIEWPORT_ROW,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_GRID_COLS,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_GRID_ROWS,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_X,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_CELL_OFFSET_Y,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_WIDTH,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_PIXEL_HEIGHT,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_X,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_Y,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_WIDTH,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_SOURCE_HEIGHT,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_PROTOCOL,
            GHOSTTY_RENDER_STATE_IMAGE_DATA_IMAGE_GENERATION,
        ]
        var images: [PlacedImage] = []
        // One 8-byte slot per field: distinct typed pointers without
        // exclusivity conflicts from nested withUnsafeMutablePointer.
        let slots = UnsafeMutablePointer<UInt64>.allocate(capacity: 18)
        defer { slots.deallocate() }
        func slot<T>(_ index: Int, _ type: T.Type) -> UnsafeMutablePointer<T> {
            UnsafeMutableRawPointer(slots.advanced(by: index)).assumingMemoryBound(to: T.self)
        }
        let pId: UnsafeMutablePointer<UInt32> = slot(0, UInt32.self)
        let pPlacement: UnsafeMutablePointer<UInt32> = slot(1, UInt32.self)
        let pLayer: UnsafeMutablePointer<Int32> = slot(2, Int32.self)
        let pZ: UnsafeMutablePointer<Int32> = slot(3, Int32.self)
        let pCol: UnsafeMutablePointer<Int32> = slot(4, Int32.self)
        let pRow: UnsafeMutablePointer<Int32> = slot(5, Int32.self)
        let pCols: UnsafeMutablePointer<UInt32> = slot(6, UInt32.self)
        let pRows: UnsafeMutablePointer<UInt32> = slot(7, UInt32.self)
        let pOX: UnsafeMutablePointer<UInt32> = slot(8, UInt32.self)
        let pOY: UnsafeMutablePointer<UInt32> = slot(9, UInt32.self)
        let pPW: UnsafeMutablePointer<UInt32> = slot(10, UInt32.self)
        let pPH: UnsafeMutablePointer<UInt32> = slot(11, UInt32.self)
        let pSX: UnsafeMutablePointer<UInt32> = slot(12, UInt32.self)
        let pSY: UnsafeMutablePointer<UInt32> = slot(13, UInt32.self)
        let pSW: UnsafeMutablePointer<UInt32> = slot(14, UInt32.self)
        let pSH: UnsafeMutablePointer<UInt32> = slot(15, UInt32.self)
        let pProto: UnsafeMutablePointer<Int32> = slot(16, Int32.self)
        let pGen: UnsafeMutablePointer<UInt64> = slot(17, UInt64.self)
        var values: [UnsafeMutableRawPointer?] = [
            UnsafeMutableRawPointer(pId), UnsafeMutableRawPointer(pPlacement),
            UnsafeMutableRawPointer(pLayer), UnsafeMutableRawPointer(pZ),
            UnsafeMutableRawPointer(pCol), UnsafeMutableRawPointer(pRow),
            UnsafeMutableRawPointer(pCols), UnsafeMutableRawPointer(pRows),
            UnsafeMutableRawPointer(pOX), UnsafeMutableRawPointer(pOY),
            UnsafeMutableRawPointer(pPW), UnsafeMutableRawPointer(pPH),
            UnsafeMutableRawPointer(pSX), UnsafeMutableRawPointer(pSY),
            UnsafeMutableRawPointer(pSW), UnsafeMutableRawPointer(pSH),
            UnsafeMutableRawPointer(pProto), UnsafeMutableRawPointer(pGen),
        ]
        while ghostty_render_state_image_iterator_next(imageIterator) {
            let status = values.withUnsafeMutableBufferPointer { vals in
                keys.withUnsafeBufferPointer { ks in
                    ghostty_render_state_image_get_multi(
                        imageIterator, keys.count, ks.baseAddress, vals.baseAddress, nil)
                }
            }
            if status != GHOSTTY_SUCCESS { continue }
            if pProto.pointee != GHOSTTY_IMAGE_PROTOCOL_KITTY.rawValue { continue }
            if pGen.pointee > imagesGeneration { imagesGeneration = pGen.pointee }
            images.append(PlacedImage(
                imageId: pId.pointee, imageGeneration: pGen.pointee,
                placementId: pPlacement.pointee, layer: pLayer.pointee, z: pZ.pointee,
                col: pCol.pointee, row: pRow.pointee, columns: pCols.pointee, rows: pRows.pointee,
                offsetX: pOX.pointee, offsetY: pOY.pointee,
                pixelWidth: pPW.pointee, pixelHeight: pPH.pointee,
                sourceX: pSX.pointee, sourceY: pSY.pointee,
                sourceWidth: pSW.pointee, sourceHeight: pSH.pointee))
        }
        return images
    }

    public func close() {
        guard !closed else { return }
        closed = true
        if counted {
            RenderState.liveInstanceCount -= 1
            counted = false
        }
        if let imageIterator { ghostty_render_state_image_iterator_free(imageIterator) }
        if let rowCells { ghostty_render_state_row_cells_free(rowCells) }
        if let rowIterator { ghostty_render_state_row_iterator_free(rowIterator) }
        if let state { ghostty_render_state_free(state) }
        imageIterator = nil
        rowCells = nil
        rowIterator = nil
        state = nil
    }

    deinit {
        close()
    }
}
